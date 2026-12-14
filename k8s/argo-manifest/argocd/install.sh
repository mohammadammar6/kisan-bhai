#!/usr/bin/env bash
set -euo pipefail

ARGOCD_VERSION="${ARGOCD_VERSION:-v3.6.6}"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply --server-side --force-conflicts \
  -n argocd \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"
kubectl -n argocd rollout status deployment/argocd-repo-server
kubectl apply -f "$SCRIPT_DIR/cmp-plugin.yaml"
kubectl patch deployment argocd-repo-server -n argocd \
  --patch-file "$SCRIPT_DIR/repo-server-patch.yaml"
kubectl -n argocd rollout status deployment/argocd-repo-server

echo "Argo CD with the Vault plugin is ready. Apply application.yaml after Vault is bootstrapped."
