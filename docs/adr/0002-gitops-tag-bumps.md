# ADR-0002: How CI updates the image in the GitOps tree

- Status: Accepted (2026-10-20); updated 2026-12-24 to match what was actually built — see "Update" below.
- Date: 2026-10-20

## Context
ArgoCD pulls from this repo, and CI also writes to it: after building and signing an image, CI records the new image digest in the repo so ArgoCD deploys it. Because it is one repo, that write creates three dangers the design must defuse:
1. **Loop** — CI writes a commit, and a commit could trigger CI again, which writes again, endlessly.
2. **Branch protection** — `master` requires a pull request and passing checks, so an automated write must have a sanctioned way in.
3. **No cluster credentials in CI** — CI may write to Git, but must never hold a credential that can reach the cluster (blast radius if CI is compromised). ArgoCD does the deploying; CI only edits a file.

## Decision
- **The bump is made by the `shomer-bot` GitHub App through a pull request.** After `app-ci` builds, scans, pushes and signs the image, a `bump` job mints a short-lived App token, writes the new `image.digest` into `charts/shomer/values.yaml` on a branch, and opens a PR. Once the required checks pass the PR is merged (auto-merge; the ruleset requires 0 approvals), and ArgoCD rolls out the new digest.
- **Why a GitHub App and not the built-in `GITHUB_TOKEN`:** `master` is branch-protected — a PR is required and three status checks (`gitleaks`, `lint & test`, `build & scan`) must pass. A direct push is rejected outright, and a PR opened with `GITHUB_TOKEN` does **not** trigger workflows, so those required checks would never run and the PR would be stuck forever. An App token opening the PR triggers them. The App holds only `contents: write` + `pull-requests: write` on this one repo; it cannot reach the cluster.
- **Loop prevention:** the bump changes only `charts/shomer/values.yaml`, which is outside `app/**`, so merging it does not re-trigger `app-ci` → no new publish → no new bump. (The bump PR itself runs `test` / `build & scan` / `gitleaks` as required checks, but `publish` and `bump` are gated to pushes on `master`, so the PR produces no image and no further bump.)
- **Image reference:** the image is tagged with the full `github.sha` (never `latest`) and the chart pins it by **digest**, so cosign and (later) Kyverno verify exactly what runs.

## Alternatives considered
- **`GITHUB_TOKEN` direct commit to `master`** → tried (PR #53) and rejected by the branch-protection ruleset; it also cannot fall back to a PR, because a `GITHUB_TOKEN` PR does not trigger the required checks. Reverted (PR #55).
- **Add `shomer-bot` to the ruleset's bypass list and keep a direct push** → simpler, but it weakens branch protection and loses the audit trail of a checked PR per deploy. Rejected in favour of the App + PR flow.
- **Argo CD Image Updater (git write-back)** → moves the write into the cluster, which then needs a Git token; same branch-protection problem, and one more component to run on kind. Revisit if the number of images grows.
- **A separate config repo** → the usual way to avoid the loop, but it undoes ADR-0001 (monorepo).

## Consequences
- This needs the `shomer-bot` GitHub App (`contents: write`, `pull-requests: write`), installed on this repo, with its private key stored as an Actions secret (backed up in Bitwarden). Tokens are minted at runtime and expire quickly; CI holds no long-lived or cluster-reaching credential.
- Every deploy is a merged PR plus a commit in `git log -- charts/shomer/values.yaml`, so rolling back is a `git revert` + PR (ArgoCD then re-syncs the old digest).
- **Autonomy boundary:** the bump PR auto-merges once the three checks are green (the ruleset requires no human approval). Requiring an approval is a one-line ruleset change if we want a human in the loop; this is the decision a future ADR-0006 may record.
- If two app merges land within seconds, the second bump PR may need a rebase before it merges; a `concurrency` block on the bump job is the hardening for that (not yet needed on a solo repo).

## Update (2026-12-24)
This supersedes an earlier 2026-12-21 reconciliation note. History, kept honest:
- The original 2026-10-20 draft planned a `shomer-bot` GitHub App committing to a kustomize-style path (`platform/gitops/components/shomer/overlays/kind/values.yaml`) with a `sha-<short>` tag.
- On 2026-12-21 the doc was reconciled to the real repo (plain Helm chart at `charts/shomer/values.yaml`, full `github.sha` tags) and, on the **mistaken assumption that `master` had no branch protection**, switched to a simpler `GITHUB_TOKEN` direct commit.
- On 2026-12-23 that direct commit (PR #53) was **rejected by the branch-protection ruleset** (`GH013`: PR required + 3 required checks), confirming protection is enabled. It was reverted (PR #55).
- The design therefore adopts the App + PR flow for kind now — which is what the original 2026-10-20 ADR intended — with the corrected specifics above (`charts/shomer/values.yaml`, full `github.sha`). The `app/**` paths filter is already in place and verified (PR #50): a chart-only change does not trigger `app-ci`.
