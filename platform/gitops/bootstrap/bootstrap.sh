#!/usr/bin/env bash
set -euo pipefail

CTX="${1:?usage: bootstrap.sh <kube-context>}"
DIR="$(cd "$(dirname "$0")" && pwd)"
ARGOCD_CHART_VERSION="10.20.2"
SEALING_KEY_DIR="${SEALING_KEY_DIR:-$HOME/.config/shomer}"

[[ -f "$SEALING_KEY_DIR/tls.key" && -f "$SEALING_KEY_DIR/tls.crt" ]] || {
  echo "sealing key not found in $SEALING_KEY_DIR (tls.key + tls.crt) - restore it from Bitwarden first" >&2
  exit 1
}

kubectl --context "$CTX" -n kube-system create secret tls shomer-sealing-key \
  --cert="$SEALING_KEY_DIR/tls.crt" --key="$SEALING_KEY_DIR/tls.key" \
  --dry-run=client -o yaml \
  | kubectl --context "$CTX" apply -f -
kubectl --context "$CTX" -n kube-system label secret shomer-sealing-key \
  sealedsecrets.bitnami.com/sealed-secrets-key=active --overwrite

helm repo add argo https://argoproj.github.io/argo-helm --force-update
helm upgrade --install argocd argo/argo-cd \
  --kube-context "$CTX" --namespace argocd --create-namespace \
  --version "$ARGOCD_CHART_VERSION" \
  --values "$DIR/argocd-values.yaml" \
  --wait

kubectl --context "$CTX" apply -f "$DIR/root-app.yaml"
