# Deploy Vault and Argo CD on kind

> **Current runbook:** Follow [`k8s/argo-manifest/argocd/README.md`](argo-manifest/argocd/README.md). It covers the persistent Vault StatefulSet, Raft backups, initialization/unsealing, Kubernetes auth, policy setup, and Argo CD AVP integration. The steps below predate persistent Vault and are retained only as historical notes.

This runbook deploys the local Vault instance, configures Kubernetes authentication for Argo CD, installs Argo CD with the Argo CD Vault Plugin (AVP), stores the application secrets in Vault, and creates the Argo CD Application.

> **Local development only:** `k8s/vault/kind.yaml` runs Vault in dev mode over HTTP with a fixed root token and in-memory storage. Anyone who can reach the Vault service can use it, and a Vault pod restart deletes all secrets. Do not use these settings for a shared or production cluster.

## 1. Check tools and select the kind cluster

Install Docker, kind, kubectl, and the Vault CLI. Check which cluster kubectl is using:

```bash
kind get clusters
kubectl config current-context
kubectl cluster-info
```

For the cluster named `main-cluster` used in the rest of this project, select its context if needed:

```bash
kubectl config use-context kind-main-cluster
```

Create it if it does not already exist:

```bash
kind create cluster --name main-cluster
kubectl config use-context kind-main-cluster
```

## 2. Deploy and configure Vault

From the repository root, run:

```bash
bash k8s/vault/bootstrap.sh
kubectl -n vault get pods,service
```

The script applies `k8s/vault/kind.yaml`, waits for the Vault deployment, enables the KV v2 engine at `secret/`, installs the AVP read policy, and configures Vault Kubernetes authentication. Vault uses its own pod service account token to call Kubernetes TokenReview; `kind.yaml` grants that service account the `system:auth-delegator` role. The Vault role only accepts the `argocd-repo-server` service account from the `argocd` namespace.

The default dev root token is `kind-vault-root`. To use another token, set `VAULT_DEV_ROOT_TOKEN` before running the script; set the same value when connecting with the Vault CLI below. The Vault manifest and script must use the same token.

## 3. Install Argo CD and its Vault plugin

Run the installer:

```bash
bash k8s/argo-manifest/argocd/install.sh
kubectl -n argocd get pods
```

The script installs the official Argo CD v3.6.6 non-HA manifest, creates the AVP plugin ConfigMap, patches the repo-server with the AVP sidecar, and waits for the updated pod. To choose another Argo CD release, set `ARGOCD_VERSION` to a published version such as `v3.6.6` before running it.

## 4. Connect the Vault CLI and store secrets

In a separate terminal, forward Vault's service port:

```bash
kubectl -n vault port-forward service/vault 8200:8200
```

In your working terminal, connect the CLI to the forwarded port and set credentials. Generate local database passwords and a Flask secret key if you do not already have them:

```bash
export VAULT_ADDR=http://127.0.0.1:8200
export VAULT_TOKEN=kind-vault-root
export MYSQL_PASSWORD="$(openssl rand -hex 24)"
export MYSQL_ROOT_PASSWORD="$(openssl rand -hex 24)"
export SECRET_KEY="$(openssl rand -hex 32)"
export OPENWEATHER_API_KEY="" # optional
```

Write the app values at the path consumed by `k8s/argo-manifest/database/vault-secrets.yaml`:

```bash
vault kv put secret/kisan-bhai/app \
  MYSQL_DATABASE=kisan_bhai \
  MYSQL_USER=kisan \
  MYSQL_PASSWORD="$MYSQL_PASSWORD" \
  MYSQL_ROOT_PASSWORD="$MYSQL_ROOT_PASSWORD" \
  SECRET_KEY="$SECRET_KEY" \
  OPENWEATHER_API_KEY="$OPENWEATHER_API_KEY"
```

If you intend to deploy the Cloudflare resources from `k8s/argo-manifest/database/vault-secrets.yaml`, also set the Cloudflare values and write them to Vault:

```bash
export CLOUDFLARE_API_TOKEN="replace-with-your-token"
export CLOUDFLARE_EMAIL="you@example.com"
export TUNNEL_TOKEN="replace-with-your-tunnel-token"

vault kv put secret/kisan-bhai/cloudflare \
  api-token="$CLOUDFLARE_API_TOKEN" \
  email="$CLOUDFLARE_EMAIL"
vault kv put secret/kisan-bhai/cloudflared TUNNEL_TOKEN="$TUNNEL_TOKEN"
```

Keep these values out of Git. For a local test without Cloudflare, remove or exclude the Cloudflare issuer, ingress, and tunnel resources from the Argo CD source path. If you keep them, install their prerequisites first: the Cloudflare issuer requires cert-manager and its CRDs, and the ingress requires an ingress controller. The issuer manifest also expects the `email` value in the Cloudflare Vault path.

## 5. Point the Argo CD Application to your Git branch

Open `k8s/argo-manifest/database/application.yaml` and confirm `repoURL`, `targetRevision`, and `path`:

```yaml
source:
  repoURL: https://github.com/mohammadammar6/kisan-bhai.git
  targetRevision: dev
  path: k8s/argo-manifest/database
  plugin:
    name: argocd-vault-plugin
```

Argo CD reads committed files from the remote repository, not uncommitted local files. Push the manifests to the chosen branch and set `targetRevision` to that branch. Then create the Application:

```bash
kubectl apply -f k8s/argo-manifest/database/application.yaml
kubectl -n argocd get applications
```

The Application's CMP discovers `kustomization.yaml`, runs `kustomize build`, then passes the rendered resources to AVP to replace the Vault placeholders. The Kustomize resource list is in `k8s/argo-manifest/database/kustomization.yaml`.

## 6. Check the deployment

Check the Argo CD Application and app workloads:

```bash
kubectl -n argocd get application kisan-bhai
kubectl -n kisan-bhai get pods,services
kubectl -n kisan-bhai rollout status statefulset/mysql
kubectl -n kisan-bhai rollout status deployment/redis
kubectl -n kisan-bhai rollout status deployment/kisan-bhai
```

If sync or secret generation fails, inspect the repo-server logs. AVP and Vault authentication errors usually point to a missing Vault KV path/key, incorrect role binding, or a repo-server restart needed after changing the plugin configuration.

```bash
kubectl -n argocd logs deployment/argocd-repo-server -c argocd-vault-plugin --tail=100
kubectl -n argocd logs deployment/argocd-repo-server -c argocd-repo-server --tail=100
```

For a Vault Kubernetes login `403`, rerun Vault bootstrap so its Kubernetes auth config uses Vault's own service-account token, then apply and reload the current CMP config:

```bash
bash k8s/vault/bootstrap.sh
kubectl apply -f k8s/argo-manifest/argocd/cmp-plugin.yaml
kubectl -n argocd rollout restart deployment/argocd-repo-server
kubectl -n argocd rollout status deployment/argocd-repo-server
```

The Vault service account must have `system:auth-delegator` (included in `k8s/vault/kind.yaml`), and the Vault role must be bound to service account `argocd-repo-server` in namespace `argocd`. A plugin error that still shows `argocd-vault-plugin generate .` means the old CMP config is still loaded; the current config runs `kustomize build . | argocd-vault-plugin generate -`.

Open the Argo CD UI through a local port-forward:

```bash
kubectl -n argocd port-forward service/argocd-server 8080:443
```

Browse to <https://localhost:8080>. The initial admin password is available with:

```bash
kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath='{.data.password}' | base64 --decode; echo
```

## Restart behavior

Vault's dev storage is in memory. If its pod restarts, run `bash k8s/vault/bootstrap.sh` again and repeat Step 4 to restore the secrets. Argo CD can then regenerate and sync the Kubernetes Secrets.
