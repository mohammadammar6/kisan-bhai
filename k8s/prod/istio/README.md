# Istio for the production application

This setup uses Istio sidecars for the web application, MySQL, and Redis. It
keeps the existing Cloudflare Tunnel and NGINX Ingress path. The web workload
accepts both plaintext from NGINX and mTLS from mesh clients; MySQL and Redis
require mTLS. Istio auto mTLS lets injected clients connect to those services
without changing the application URLs.

## Install Istio

The Helm chart version is pinned to Istio 1.32.2. The chart source below is the
current official Helm repository. Istio 1.32 supports Kubernetes 1.33 through
1.37; check the target cluster version before installing.

Install the CRDs first, then the control plane:

```sh
helm repo add istio https://blob.istio.io/istio-release/charts
helm repo update

helm upgrade --install istio-base istio/base \
  --version 1.32.2 \
  --namespace istio-system \
  --create-namespace \
  --wait

helm upgrade --install istiod istio/istiod \
  --version 1.32.2 \
  --namespace istio-system \
  --values k8s/prod/istio/istiod-values.yaml \
  --wait
```

Native sidecars are enabled because the web pod has init containers that need
to reach MySQL and Redis before the web container starts.

## Keep the Istio Applications healthy in kind-stage

The Istio chart creates a CPU-based HPA for `istiod`. `metrics-server.yaml`
adds the Metrics Server Helm chart to `kind-stage`, which provides the
`metrics.k8s.io` API that HPA needs. The `--kubelet-insecure-tls` override is
only for this local kind cluster's kubelet certificates; remove it for a
cluster with kubelet certificates signed by a trusted CA.

The Istio validating webhooks update their `caBundle` after `istiod` starts.
The Application manifests leave that field under normal Argo CD drift
detection. This means Argo CD may continue to report the webhook resources as
OutOfSync after Istio writes its runtime CA bundle. Eliminating that drift
without ignoring the field requires managing the webhook certificate and CA
bundle as an explicit, stable configuration shared by the Istio chart and the
webhook; a GitOps diff rule alone cannot make a dynamically generated value
match the chart's rendered value.

Apply the Metrics Server Application manifest to the Argo CD cluster after
the Istio Applications are configured:

```sh
kubectl apply -f k8s/prod/istio/metrics-server.yaml
```

Argo CD installs it into `kind-stage`. After Metrics Server becomes ready, wait
for a metrics collection interval and check `kubectl --context kind-stage top
pods -n istio-system` and the `istiod` HPA status. The HPA should then report a
CPU value instead of `<unknown>`.

## Point Argo CD at production manifests

The production `database` and `kisan-app` Application manifests now point to
`k8s/prod/database` and `k8s/prod/kisan-app`. Apply those Application objects
through your normal Argo CD bootstrap process, then sync `database` before
`kisan-app`. Both use AVP, so do not apply the Kustomizations directly with
`kubectl`; that would send the Vault placeholders to Kubernetes unchanged.

These `k8s/prod` files are currently untracked in the workspace. Since both
Applications read the remote `dev` branch, add and push the files there before
Argo CD can render the new paths.

After the sync, the app, MySQL, and Redis pods should be recreated with an
`istio-proxy` container. The NGINX ingress controller and Cloudflare Tunnel
remain outside the mesh.
