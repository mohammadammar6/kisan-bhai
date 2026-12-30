# Vault and Argo CD on kind

This folder contains the Argo CD install helper, the AVP Config Management Plugin (CMP), the repo-server patch, and the Argo CD `Application`. Vault's StatefulSet and its Raft/storage manifests are in `k8s/vault/kind.yaml`; Vault policy and authentication setup scripts are in `k8s/vault/`.

## What gets deployed

- Vault runs as a one replica StatefulSet using integrated Raft storage. `data-vault-0` is its data PVC; `vault-backups` is a separate PVC mounted at `/vault/backup` for Raft snapshots.
- Argo CD is installed from the official upstream manifest. A CMP sidecar runs `kustomize build .` and pipes the result to Argo CD Vault Plugin (AVP).
- The repo-server's Kubernetes service account authenticates to Vault's Kubernetes auth method. AVP reads only `secret/data/kisan-bhai/*` under the policy in `k8s/vault/argocd-policy.hcl`.
- The sample Argo CD Application points at `k8s/argo-manifest/database`, whose `kustomization.yaml` lists the resources AVP renders.

This is a local kind example: Vault listens over HTTP, has a single Raft member, and the setup uses the initial root token for administration. Use TLS, a proper seal, least-privilege admin credentials, and a supported HA configuration for shared/production clusters.

The Vault API listener is HTTP on port 8200. Raft cluster traffic on port 8201 uses TLS; `cluster_addr` is set to the pod's headless service DNS name and is also supplied through `VAULT_CLUSTER_ADDR`.

The Vault image entrypoint automatically loads configuration from `/vault/config` when started with `server`; the StatefulSet therefore starts it with `args: ["server"]` and skips the entrypoint's ownership change on the read-only ConfigMap mount. Do not add a second `-config=/vault/config/server.hcl` argument, which would load the same listener twice.

## Prerequisites

Install Docker, kind, kubectl, and the Vault CLI. From the repository root, select or create the kind cluster:

```bash
kind create cluster --name main-cluster # skip if it already exists
kubectl config use-context kind-main-cluster
kubectl cluster-info
```

The manifests use the cluster's default StorageClass. Check that it can provision persistent volumes before proceeding:

```bash
kubectl get storageclass
```

## 1. Deploy and initialize Vault

Apply the Vault namespace, RBAC, services, StatefulSet, data PVC, and backup PVC:

```bash
bash k8s/vault/bootstrap.sh
kubectl -n vault get pods,pvc,services
```

Initialize Vault once and store the output (unseal keys and initial root token) securely outside Git. The example uses the default Shamir key shares and threshold printed by Vault:

```bash
kubectl -n vault exec -it vault-0 -- vault operator init
```

Unseal the pod with the required distinct keys. Run the command once for each key requested until `Sealed` is `false`:

```bash
kubectl -n vault exec -it vault-0 -- vault operator unseal
```

After initialization, Vault starts sealed whenever its pod restarts. Unseal it again with the saved keys. The data persists on `data-vault-0`.

## 2. Install Argo CD and AVP

Install Argo CD and configure the CMP sidecar:

```bash
bash k8s/argo-manifest/argocd/install.sh
kubectl -n argocd get pods
```

The helper defaults to Argo CD `v3.6.6`; set `ARGOCD_VERSION` to choose a different upstream release. The patch downloads AVP `1.18.1` when the repo-server pod starts.

## 3. Configure Vault Kubernetes auth and policy

Set the initial root token in your shell (do not save it in a manifest or commit it), then run the idempotent setup script:

```bash
export VAULT_TOKEN='<initial-root-token>'
bash k8s/vault/configure-auth.sh
unset VAULT_TOKEN
```

The setup enables KV v2 at `secret/`, installs the `argocd-vault-plugin` policy, enables the Kubernetes auth mount, and configures its API address and cluster CA. In `k8s/vault/kind.yaml`, the `vault-auth-delegator` ClusterRoleBinding grants `system:auth-delegator` to the `argocd-repo-server` service account. Since the auth config sets `disable_local_ca_jwt=true`, Kubernetes auth uses the login JWT for TokenReview. The role `argocd-repo-server` accepts only that service account in namespace `argocd` and issues a one-hour token with the read-only AVP policy.

The policy is deliberately scoped to the application's KV v2 data paths:

```hcl
path "secret/data/kisan-bhai/*" {
  capabilities = ["read"]
}
```

## 4. Put application values in Vault

Open a Vault port-forward in one terminal:

```bash
kubectl -n vault port-forward service/vault 8200:8200
```

In another terminal, log in using the initial root token and write the KV values referenced by `k8s/argo-manifest/database/vault-secrets.yaml`:

```bash
export VAULT_ADDR=http://127.0.0.1:8200
vault login '<initial-root-token>'
export MYSQL_PASSWORD="$(openssl rand -hex 24)"
export MYSQL_ROOT_PASSWORD="$(openssl rand -hex 24)"
export SECRET_KEY="$(openssl rand -hex 32)"
export OPENWEATHER_API_KEY=''

vault kv put secret/kisan-bhai/app \
  MYSQL_DATABASE=kisan_bhai \
  MYSQL_USER=kisan \
  MYSQL_PASSWORD="$MYSQL_PASSWORD" \
  MYSQL_ROOT_PASSWORD="$MYSQL_ROOT_PASSWORD" \
  SECRET_KEY="$SECRET_KEY" \
  OPENWEATHER_API_KEY="$OPENWEATHER_API_KEY"
```

Cloudflare Secrets are optional and live in `k8s/argo-manifest/database/vault-secrets-cloudflare.yaml`. To enable them, first add that filename under `resources` in `k8s/argo-manifest/database/kustomization.yaml`, then write the actual credentials to Vault:

```bash
vault kv put secret/kisan-bhai/cloudflare \
  api-token='replace-with-your-token' \
  email='you@example.com'
vault kv put secret/kisan-bhai/cloudflared TUNNEL_TOKEN='replace-with-your-tunnel-token'
```

Those Secrets require cert-manager and the `cloudflare-tunnel` namespace to exist before syncing. The related issuer, ingress, and tunnel workloads also require their CRDs and controllers. Configure those prerequisites before enabling the optional file. Keep all credentials out of Git.

## 5. Create the Argo CD Application

Set `repoURL` and `targetRevision` in `application.yaml` to a repository and branch containing your committed manifests. Argo CD reads the remote Git revision, not uncommitted local files. Then apply the Application:

```bash
kubectl apply -f k8s/argo-manifest/argocd/application.yaml
kubectl -n argocd get applications
```

The CMP discovers `kustomization.yaml`, renders that Kustomize root, and passes the YAML to AVP. AVP exchanges `<KEY>` placeholders for values in the Vault path specified by each resource's `avp.kubernetes.io/path` annotation. For KV v2, the annotation uses the API path, such as `secret/data/kisan-bhai/app`.

## 6. Verify and troubleshoot

```bash
kubectl -n argocd get application kisan-bhai
kubectl -n argocd logs deployment/argocd-repo-server -c argocd-vault-plugin --tail=100
kubectl -n argocd logs deployment/argocd-repo-server -c argocd-repo-server --tail=100
```

For Vault auth `403` errors, check that the repo-server pod uses service account `argocd-repo-server`, that the auth role has the exact namespace/name bindings, that the ClusterRoleBinding includes that service account, and that Vault is unsealed. After changing CMP config, restart the repo-server:

```bash
kubectl -n argocd rollout restart deployment/argocd-repo-server
kubectl -n argocd rollout status deployment/argocd-repo-server
```

If AVP reports `Could not find secrets at path`, a rendered resource references a KV path that has not been written to Vault. The default database Kustomization only needs `secret/kisan-bhai/app`; add `vault-secrets-cloudflare.yaml` to the Kustomization only after writing both Cloudflare paths. If AVP reports a missing key, compare each placeholder with the keys stored at that exact KV path. A Kustomize error generally means a referenced resource is missing from the database `kustomization.yaml` or is invalid YAML.

If Argo CD waits for `PersistentVolumeClaim/mysql-data` to become healthy while the claim event says `WaitForFirstConsumer`, the storage class needs a consumer pod before it can bind the claim. The database Kustomization applies a patch that sets `SkipHealthCheck=true` for the PVC in wave `0`, then applies the MySQL StatefulSet in wave `1`. This lets Argo CD create the consumer pod so the local-path provisioner can bind the PVC. The Secret stays in wave `-1` so credentials exist before MySQL starts.

Access the UI locally with:

```bash
kubectl -n argocd port-forward service/argocd-server 8080:443
```

Open <https://localhost:8080>. Retrieve the initial admin password with:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 --decode; echo
```

## 7. Save and restore Vault backups

Save a Raft snapshot into the separate backup PVC. Use a timestamped filename and keep a copy outside the cluster as well:

```bash
SNAPSHOT="vault-$(date -u +%Y%m%dT%H%M%SZ).snap"
kubectl -n vault exec vault-0 -- vault operator raft snapshot save "/vault/backup/$SNAPSHOT"
kubectl -n vault exec vault-0 -- ls -lh "/vault/backup/$SNAPSHOT"
kubectl -n vault cp "vault/vault-0:/vault/backup/$SNAPSHOT" "./$SNAPSHOT"
```

Snapshots contain Vault secrets and must be protected like the unseal keys and root token. To restore a snapshot, use a fresh initialized Vault cluster and follow Vault's Raft snapshot restore procedure with an authorized operator token. The snapshot PVC is separate from the Raft data PVC, so deleting/recreating the data claim does not delete the backup claim.

## connect argocd to the other cluster

1. Create Service Account and clusterrolebing in the target cluster

```
apiVersion: v1
kind: ServiceAccount
metadata:
  name: argocd-manager
  namespace: kube-system
---
apiVersion: rbac.authorization.k8s.io/v1
kind: ClusterRoleBinding
metadata:
  name: argocd-manager-role-binding
roleRef:
  apiGroup: rbac.authorization.k8s.io
  kind: ClusterRole
  name: cluster-admin
subjects:
  - kind: ServiceAccount
    name: argocd-manager
    namespace: kube-system
```
2. Collect the cluster details
```
kubectl config view --raw \
  --minify \
  --context kind-kind-stage \
  -o jsonpath='{.clusters[0].cluster.server}'
```
```
kubectl config view --raw \
  --minify \
  --context kind-kind-stage \
  -o jsonpath='{.clusters[0].cluster.certificate-authority-data}'  
```
3. Create the cluster secret to the source cluster

```
apiVersion: v1
kind: Secret

metadata:
  name: cluster-kind-stage
  namespace: argocd
  labels:
    argocd.argoproj.io/secret-type: cluster

type: Opaque

stringData:
  name: kind-stage

  server: "https://YOUR_REACHABLE_API_ENDPOINT:6443"

  config: |
    {
      "bearerToken": "YOUR_SERVICE_ACCOUNT_TOKEN",
      "tlsClientConfig": {
        "insecure": false,
        "caData": "YOUR_BASE64_CA_CERTIFICATE"
      }
    }
```    