#!/usr/bin/env bash
set -euo pipefail

NAMESPACE="${VAULT_NAMESPACE:-vault}"
ROOT_TOKEN="${VAULT_DEV_ROOT_TOKEN:-kind-vault-root}"

vault_cli() {
  kubectl -n "$NAMESPACE" exec deploy/vault -- env VAULT_ADDR=http://127.0.0.1:8200 VAULT_TOKEN="$ROOT_TOKEN" vault "$@"
}

kubectl apply -f "$(dirname "$0")/kind.yaml"
kubectl -n "$NAMESPACE" rollout status deployment/vault

vault_cli secrets enable -path=secret kv-v2 2>/dev/null || true
vault_cli policy write argocd-vault-plugin "$(dirname "$0")/argocd-policy.hcl"
vault_cli auth enable kubernetes 2>/dev/null || true
vault_cli write auth/kubernetes/config \
  kubernetes_host="https://${KUBERNETES_SERVICE_HOST:-kubernetes.default.svc}:${KUBERNETES_SERVICE_PORT_HTTPS:-443}" \
  disable_local_ca_jwt=true
vault_cli write auth/kubernetes/role/argocd-repo-server \
  bound_service_account_names=argocd-repo-server \
  bound_service_account_namespaces=argocd \
  token_policies=argocd-vault-plugin \
  token_ttl=1h

cat <<'EOF'
Vault is configured for the Argo CD repo-server Kubernetes service account.
Store KV v2 values at secret/kisan-bhai/app, secret/kisan-bhai/cloudflare,
and secret/kisan-bhai/cloudflared. In this dev deployment the data is lost
when the Vault pod restarts.
EOF
