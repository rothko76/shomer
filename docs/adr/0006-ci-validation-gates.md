# ADR-0006: CI validation gates for manifests, pinned to the renderer of record

- Status: Accepted
- Date: 2026-12-27

## Context
The application had CI (lint, test, build, image scan) from M2, but the Kubernetes manifests did not. The Helm chart in `charts/shomer` and the platform manifests in `platform/gitops` (ArgoCD Applications, bootstrap) could reach `master` unvalidated — a broken template or an invalid object would only fail at deploy time, inside the cluster, with no pre-merge signal.

A second issue surfaced while designing the chart gate: the chart's deployed form is not rendered by local or CI Helm, but by the Helm binary bundled inside ArgoCD's repo-server. `kubectl -n argocd exec deploy/argocd-repo-server -- helm version --short` returned `v4.3.2` (ArgoCD v3.6.3), while the local and intended-CI Helm was `3.20.2` — a major-version gap between what is linted and what actually deploys.

## Decision
- Add CI gates that validate the manifests before merge, mirroring the app pipeline:
  - `chart-ci` for `charts/shomer`: `helm lint` + `helm template` (render). Implemented (#61).
  - `platform-ci` for the platform manifests (ArgoCD Applications, bootstrap). Planned — the same decision, applied again (#69).
- Pin CI's Helm to **ArgoCD's bundled version (v4.3.2)**, the renderer of record — not to local Helm. CI must validate what actually deploys.
- Make these gates **required status checks** on the `master` ruleset. A gate must **block**, not merely report: a red manifest check means the PR cannot merge.

## Alternatives considered
- No manifest CI (status quo) → a broken chart or manifest reaches `master` and fails only at sync time, behind a green PR. Rejected.
- Report-only checks (run but not required) → surfaces problems but does not prevent the bad merge; the value of a gate is the enforcement. Rejected.
- Pin CI Helm to the local version (3.20.x) → would validate with a different major version than ArgoCD uses, so CI could pass a chart ArgoCD then renders differently. Rejected: match the renderer of record.

## Consequences
- A broken chart can no longer reach `master`: proven with a before/after — a chart with an unclosed `{{ }}` passed the three pre-existing checks when no gate existed, then failed once `chart-ci` existed and was required.
- The CI toolchain now tracks ArgoCD's renderer: when ArgoCD (and its bundled Helm) is upgraded, the pinned CI Helm version must be bumped to match. A maintenance item, not a one-off.
- Required checks apply to every PR, including the `shomer-bot` bump PRs — which is correct; they pass the same gates.
- Trade-off: more required checks means slightly slower PRs. Acceptable for the safety.
- `kubeconform` is a planned second layer for `chart-ci`: `helm lint` catches parse/template errors but not render-valid-yet-schema-invalid objects (e.g. `replicas: "three"`). Deferred (#70).
- Rule learned: the authoritative renderer is the one that produces the deployed manifests (ArgoCD's repo-server Helm), so that is the version CI must pin — validating against a different renderer gives false confidence.