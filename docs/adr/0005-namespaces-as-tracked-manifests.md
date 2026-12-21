# ADR-0005: Namespaces declared as tracked manifests

- Status: Accepted
- Date: 2026-12-20

## Context
The Shomer namespace must carry Pod Security Admission labels (`enforce` and `warn` = `restricted`). The first approach set them through ArgoCD's `managedNamespaceMetadata`, together with `CreateNamespace=true` on the shomer Application.

## Problem found
`managedNamespaceMetadata` is only applied during a sync, and the namespace itself is not a resource the Application tracks, so drift on it is not detected. Removing the `enforce` label by hand left the app showing Synced/Healthy while PSA enforcement was silently off — a security regression with a green dashboard. This was found by testing: removing a label and watching whether selfHeal restored it (it did not).

## Decision
- Declare the namespace as its own manifest in `platform/gitops/apps/` (tracked by the root app), carrying the PSA labels.
- Annotate it `argocd.argoproj.io/sync-wave: "-1"` so it is created before the workloads, and `argocd.argoproj.io/sync-options: Prune=false` so it is never auto-deleted.
- Remove `CreateNamespace=true` and `managedNamespaceMetadata` from the shomer Application.

## Alternatives considered
- `managedNamespaceMetadata` (the original approach) → not drift-checked; the failure described above.
- A Namespace template inside the chart → couples the namespace lifecycle to the app and conflicts with Helm's `-n` / `--create-namespace` conventions. A namespace is cluster-scoped shared infrastructure, better owned by the root app.
- A Kyverno policy requiring PSA labels → good defense-in-depth, but an admission policy is a backstop, not a substitute for declaring the namespace. Deferred to the backlog.

## Consequences
- Drift on the namespace (such as a removed label) now makes the root app OutOfSync and selfHeal restores it (verified: the label returned in under 10s).
- Rule learned: an object is healed only by the app whose source path contains its manifest; if no app's path contains it, nothing heals it.
- `Prune=false` means deleting the file in Git will not delete the namespace; a deliberate namespace removal is a manual step.
- Sync waves order creation so the namespace exists before anything deployed into it.
