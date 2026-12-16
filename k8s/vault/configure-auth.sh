#!/usr/bin/env bash
set -euo pipefail

: "${VAULT_TOKEN:?Set VAULT_TOKEN to the Vault initial root token (or an admin token)}"
NAMESPACE="${VAULT_NAMESPACE:-vault}"
POD="${VAULT_POD:-vault-0}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

vault_cli() {
  kubectl -n "$NAMESPACE" exec "$POD" -- env VAULT_ADDR=http://127.0.0.1:8200 VAULT_TOKEN="$VAULT_TOKEN" vault "$@"
}
vault_cli_stdin() {
  kubectl -n "$NAMESPACE" exec -i "$POD" -- env VAULT_ADDR=http://127.0.0.1:8200 VAULT_TOKEN="$VAULT_TOKEN" vault "$@"
}

vault_cli secrets enable -path=secret kv-v2 2>/dev/null || true
vault_cli_stdin policy write argocd-vault-plugin - < "$SCRIPT_DIR/argocd-policy.hcl"
vault_cli auth enable kubernetes 2>/dev/null || true

KUBERNETES_CA="$(kubectl -n "$NAMESPACE" exec "$POD" -- cat /var/run/secrets/kubernetes.io/serviceaccount/ca.crt)"
vault_cli write auth/kubernetes/config \
  kubernetes_host="https://${KUBERNETES_SERVICE_HOST:-kubernetes.default.svc}:${KUBERNETES_SERVICE_PORT_HTTPS:-443}" \
  kubernetes_ca_cert="$KUBERNETES_CA" \
  disable_local_ca_jwt=true
vault_cli write auth/kubernetes/role/argocd-repo-server \
  bound_service_account_names=argocd-repo-server \
  bound_service_account_namespaces=argocd \
  token_policies=argocd-vault-plugin \
  token_ttl=1h

echo "KV v2, the AVP read policy, Kubernetes auth, and the Argo CD role are configured."
