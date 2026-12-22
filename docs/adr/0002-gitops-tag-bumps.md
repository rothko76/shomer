# ADR-0002: How CI updates the image in the GitOps tree

- Status: Accepted (2026-10-20); updated 2026-12-21 to match what was actually built — see "Update" below.
- Date: 2026-10-20

## Context
ArgoCD pulls from this repo, and CI also writes to it: after building and signing an image, CI records the new image digest in the repo so ArgoCD deploys it. Because it is one repo, that write creates three dangers the design must defuse:
1. **Loop** — CI writes a commit, and a commit could trigger CI again, which writes again, endlessly.
2. **Branch protection** — `master` requires PRs, so an automated write must have a sanctioned way in.
3. **No cluster credentials in CI** — CI may write to Git, but must never hold a credential that can reach the cluster (blast radius if CI is compromised). ArgoCD does the deploying; CI only edits a file.

## Decision
- **kind (current): direct commit by CI using the built-in `GITHUB_TOKEN`.** After `app-ci` builds, scans, pushes and signs the image, a final step writes the new `image.digest` into `charts/shomer/values.yaml` and commits it to `master`. ArgoCD then rolls it out. The commit uses `GITHUB_TOKEN` with `contents: write` only — it can write the repo, it cannot reach the cluster.
- **Loop prevention, in layers (either one suffices; we keep both):**
  1. `app-ci` triggers only on `app/**` (paths filter). The bump touches `charts/shomer/values.yaml`, which is not under `app/**`, so it does not retrigger the workflow.
  2. GitHub does not start a new workflow run for commits made with `GITHUB_TOKEN`, so the bump commit cannot trigger `app-ci` regardless of path.
- **Image reference:** the image is tagged with the full `github.sha` (never `latest`) and the chart pins it by **digest**, so cosign and (later) Kyverno verify exactly what runs.
- **EKS / branch protection (later): promotion by PR via a GitHub App.** Once `master` is branch-protected, or when promoting to a real environment, the bump becomes a PR a human approves, opened by a dedicated GitHub App (`shomer-bot`). This is required then because a PR opened with `GITHUB_TOKEN` does not trigger workflows, so the required checks would never run; an App token does. The App's key would live in an Actions secret (backed up in Bitwarden).

## Alternatives considered
- **A GitHub App now (instead of `GITHUB_TOKEN`)** → unnecessary while `master` has no branch protection and the loop is already prevented. Deferred to the branch-protection / EKS phase, where it becomes necessary.
- **Argo CD Image Updater (git write-back)** → moves the write into the cluster, which then needs a Git token; same branch-protection problem, and one more component to run on kind. Revisit if the number of images grows.
- **A PR for every kind deploy** → easier to audit, but adds a PR to review on every merge for a throwaway local environment. Kept for the EKS phase instead.
- **A separate config repo** → the usual way to avoid the loop, but it undoes ADR-0001 (monorepo).

## Consequences
- The only credential CI holds for this is `GITHUB_TOKEN` (`contents: write`), which is short-lived, repo-scoped, and cannot reach any cluster.
- Every kind deploy is a visible commit in `git log -- charts/shomer/values.yaml`, so rolling back is a `git revert` + merge (ArgoCD then re-syncs the old digest).
- When branch protection is introduced, this decision must be revisited to add the `shomer-bot` GitHub App and the PR flow (a future ADR will supersede this part).

## Update (2026-12-21)
The original 2026-10-20 draft assumed a world that was never built: it named a kustomize-style path (`platform/gitops/components/shomer/overlays/kind/values.yaml`), a `sha-<short>` tag, and a `shomer-bot` GitHub App on a branch-protection bypass list. In reality the deploy file is `charts/shomer/values.yaml` (a plain Helm chart), images are tagged with the full `github.sha`, and `master` has no branch protection yet. The `app/**` paths filter was added (PR #50) and verified: a chart-only change no longer triggers `app-ci`. Given no branch protection, the simpler `GITHUB_TOKEN` direct commit satisfies all three original dangers, so the GitHub App is deferred to the branch-protection / EKS phase. The automated bump step itself is the next implementation task; digest bumps are manual until then.
