#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NAMESPACE="${VAULT_NAMESPACE:-vault}"

kubectl apply -f "$SCRIPT_DIR/kind.yaml"
kubectl -n "$NAMESPACE" wait --for=jsonpath='{.status.phase}'=Running pod/vault-0 --timeout=180s
cat <<'EOF'
Vault has started. Initialize it once, save the unseal keys and initial root
token securely, then unseal it after initialization and every restart:

  kubectl -n vault exec -it vault-0 -- vault operator init
  kubectl -n vault exec -it vault-0 -- vault operator unseal

Repeat the unseal command with separate keys until Vault reports unsealed.
Then configure the AVP policy and Kubernetes auth with:

  VAULT_TOKEN='<initial-root-token>' bash k8s/vault/configure-auth.sh

The Raft data is on the data-vault-0 PVC. Snapshots can be saved to the
vault-backups PVC; see k8s/argo-manifest/argocd/README.md.
EOF
