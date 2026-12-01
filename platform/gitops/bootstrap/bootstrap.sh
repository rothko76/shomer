#!/usr/bin/env bash
set -euo pipefail

CTX="${1:?usage: bootstrap.sh <kube-context>}"
DIR="$(cd "$(dirname "$0")" && pwd)"
ARGOCD_CHART_VERSION="10.20.2"

helm repo add argo https://argoproj.github.io/argo-helm --force-update
helm upgrade --install argocd argo/argo-cd \
  --kube-context "$CTX" --namespace argocd --create-namespace \
  --version "$ARGOCD_CHART_VERSION" \
  --values "$DIR/argocd-values.yaml" \
  --wait

kubectl --context "$CTX" apply -f "$DIR/root-app.yaml"
