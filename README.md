# shomer

Autonomous SRE agent that investigates Kubernetes alerts, running on a GitOps platform with SLOs,
chaos testing, and supply-chain security.

> Work in progress. See [docs/PROJECT_BRIEF.md](docs/PROJECT_BRIEF.md) for the full brief and
> [docs/adr/](docs/adr/) for design decisions.


## How it works

1. **Alert in.** Alertmanager POSTs to `/webhook/alertmanager` with a bearer token
   (`SHOMER_WEBHOOK_TOKEN`); requests without a valid token get a 401.
2. **Filter.** Only `firing` alerts are investigated, and each fingerprint at most once per
   dedupe window (15 min), since Alertmanager re-sends firing alerts every `repeat_interval`.
3. **Ack fast.** The service returns `202 Accepted` immediately and investigates in a background
   task, so Alertmanager doesn't time out and retry. At most 2 investigations run at once.
4. **Investigate.** An LLM tool-calling loop: each step the model either calls a read-only tool
   (Kubernetes pods/events/logs, Prometheus queries) and gets the result back, or returns a
   diagnosis. Bounded by `max_steps` (then a forced final answer) and a duplicate-call guard.
5. **Notify.** The diagnosis is posted to Slack (Block Kit), or logged when no webhook is set.
6. **Observe.** `/metrics` exposes request latency/errors (for the agent's SLO), investigation
   outcomes, tool calls and LLM token usage.

**Safety:** the agent can't change the cluster. Its tools only call read APIs, a test
(`tests/test_readonly.py`) fails CI on any mutating Kubernetes call, and read-only RBAC
(get/list/watch) is planned with the Helm chart (M3).

## Running locally

```bash
make up                                  # kind cluster "shomer" via Terraform
make scenario SCENARIO=crashloop         # inject a fault
cd app && cp .env.example .env           # set SHOMER_LLM_API_KEY
uv sync && uv run uvicorn --factory shomer.api:app
./scenarios/fire-alert.sh crashloop      # send the matching Alertmanager payload
```

## Verify the image

Images are published to `ghcr.io/rothko76/shomer`, tagged with the commit SHA, signed keyless
with cosign and carrying a signed CycloneDX SBOM. To verify:

```bash
cosign verify ghcr.io/rothko76/shomer:<sha> \
  --certificate-identity "https://github.com/rothko76/shomer/.github/workflows/app-ci.yml@refs/heads/master" \
  --certificate-oidc-issuer "https://token.actions.githubusercontent.com"
```
Use `cosign verify-attestation --type cyclonedx` with the same flags for the SBOM.


## How to add or change a secret

Secrets are committed as an encrypted `SealedSecret` (`charts/shomer/templates/sealedsecret.yaml`); only the controller in the cluster can decrypt it. The public cert used for sealing is `platform/gitops/bootstrap/sealed-secrets.crt`. **Never commit plaintext — only the sealed file goes in Git.**

### Add a new secret

Seal just the new value into the existing file with `--merge-into` (the other entries are left untouched):

```bash
kubectl create secret generic shomer-secrets -n shomer \
  --from-literal=<KEY>="<value>" \
  --dry-run=client -o yaml \
| kubeseal --cert platform/gitops/bootstrap/sealed-secrets.crt --format yaml \
  --merge-into charts/shomer/templates/sealedsecret.yaml
```

Then wire it into the pod: add a `secretKeyRef` entry for `<KEY>` to `charts/shomer/templates/deployment.yaml`. The `key` in the `secretKeyRef` must match the entry name in the SealedSecret.

### Rotate / full re-seal

Rebuild the whole SealedSecret from all values (use this when rotating, or when you have every value to hand). Values are read from `app/.env`:

```bash
export SHOMER_LLM_API_KEY="$(sed -n 's/^SHOMER_LLM_API_KEY=//p' app/.env)"
export SHOMER_WEBHOOK_TOKEN="$(sed -n 's/^SHOMER_WEBHOOK_TOKEN=//p' app/.env)"
echo "${#SHOMER_LLM_API_KEY} ${#SHOMER_WEBHOOK_TOKEN}"   # lengths only, to sanity-check

kubectl create secret generic shomer-secrets -n shomer \
  --from-literal=SHOMER_LLM_API_KEY="$SHOMER_LLM_API_KEY" \
  --from-literal=SHOMER_WEBHOOK_TOKEN="$SHOMER_WEBHOOK_TOKEN" \
  --dry-run=client -o yaml \
| kubeseal --cert platform/gitops/bootstrap/sealed-secrets.crt --format yaml \
> charts/shomer/templates/sealedsecret.yaml

unset SHOMER_LLM_API_KEY SHOMER_WEBHOOK_TOKEN
```

### Remove a secret

Delete its entry from the SealedSecret **and** its `secretKeyRef` from the chart. Nothing needs re-sealing (`--merge-into` only adds, so a stale entry would otherwise linger).

### Rotation gotcha

Changing a value updates the Kubernetes Secret, but the running pod reads env vars only at container start, and a SealedSecret change doesn't alter the pod template, so no rollout is triggered. Restart to pick up the new value:

```bash
kubectl rollout restart deploy/shomer -n shomer
```

## Roadmap — v1

**M0 – Repo foundation**
- [x] CLAUDE.md, README skeleton, `.gitignore`, Makefile, ADR-0001 (monorepo) and ADR-0002 (tag bumps)
- [x] Branch protection on `master` (PR required, status checks)

**M1 – Agent app (local)**
- [x] `app/` with uv, ruff, mypy, pytest. Port read-only k8s tools from ai-ops-agent (drop mutating tools, approval gate, weather, Redis)
- [x] OpenAI-compatible LLM client (OpenRouter, Ollama fallback); agent loop with a max-steps cap
- [x] Prometheus query tool
- [x] `/webhook/alertmanager` → investigate → Slack message (Block Kit), `/healthz`, `/metrics` (request latency/errors for the SLO)
- [x] Unit tests with mocked LLM, k8s and Prometheus

**M2 – CI**
- [x] `app-ci.yml`: lint, test, multi-stage non-root image, Trivy (fail on HIGH/CRITICAL), Syft SBOM attached, cosign keyless sign, push GHCR
- [x] Keyless signing via GitHub Actions OIDC (`id-token: write` on the signing job only); `cosign verify` with pinned certificate identity and issuer
- [x] Dependency scanning: Trivy scans OS and Python packages in the built image (no separate pip-audit/osv)
- [x] Dependabot with a cooldown for uv, Docker and GitHub Actions
- [x] GitHub Actions pinned by commit SHA

**M3 – Platform on kind**
- [x] Terraform `modules/kind-cluster` + `envs/kind` (single cluster, ingress port mappings)
- [ ] ArgoCD installed + root app-of-apps bootstrapped (`make up && make bootstrap` from zero)
- [ ] Sealed Secrets controller; sealed OpenRouter key + Slack webhook
- [ ] Helm chart `charts/shomer` (read-only RBAC, ServiceMonitor, NetworkPolicy, restricted Pod Security)
- [ ] Agent deployed via ArgoCD, image tag bump flows CI → Git → ArgoCD sync
- [ ] `chart-ci.yml`, `platform-ci.yml` (lint/validate only)

**M4 – Observability + SLO**
- [ ] kube-prometheus-stack via ArgoCD (Prometheus, Grafana, Alertmanager)
- [ ] One SLO (agent webhook availability or latency) via Sloth → multi-window burn-rate alerts
- [ ] Alertmanager route: workload alerts → agent webhook. Grafana dashboard as code
- [ ] Runbook for the SLO alert
- [ ] Agent audit metrics on `/metrics`: tool calls by tool and outcome, LLM tokens and steps per investigation; a Grafana panel for them

**M5 – End-to-end + PR reviewer**
- [ ] Port one scenario (e.g. crashloop) → alert fires → agent posts diagnosis to Slack
- [ ] `claude-review.yml` (claude-code-action@v1) with per-run, per-workflow and account guardrails from the brief
- [ ] Agent threat model (`docs/threat-model.md`) for the SRE agent and the CI agents: inputs an attacker controls (alert labels, logs, PR content → prompt injection), credentials each agent holds, blast radius, mitigations

**M6 – Publish**
- [ ] README: architecture diagram, quickstart, design decisions, "what I'd do in production"
- [ ] README "Autonomy boundaries" section: what the agents do on their own vs. what needs human approval (read-only diagnosis; fix PRs and merges are human-approved)
- [ ] Archive ai-ops-agent with a pointer; make repo public; tag `v1.0.0`

Stretch: kind integration test inside the CI runner (otherwise first item in v1.1).

**Later:** two-cluster split (management cluster for ArgoCD + agent, target cluster for
workloads), EKS (with GitHub Actions OIDC → AWS IAM role instead of static keys, and IRSA/Pod Identity for the agent; IAM Identity Center (SSO) for human access, no IAM users), Argo Rollouts canary, Loki/Tempo, MCP tool server, fix PRs, chaos + postmortem, Kyverno `verifyImages` (enforce cosign signatures at admission).
Full list in the [brief](docs/PROJECT_BRIEF.md#later-iterations).

## Credits
The starting idea comes from the DevOps mentor–mentee group roadmap
([yehudasho/dinghy-mentor-mentee](https://github.com/yehudasho/dinghy-mentor-mentee)).
This repo is my own design, not a fork.
