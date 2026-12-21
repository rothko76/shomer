# ADR-0003: Sealed Secrets with your own key

- Status: Accepted
- Date: 2026-12-20

## Context
The agent needs secrets (LLM API key, webhook token) when running inside the cluster.
Secrets must live in Git with the rest of the GitOps config, but must not be readable there, and the pipeline must never hold a credential that can reach the cluster.

## Decision
- Bring Your Own Key (BYOK). We generate our own RSA key and back it up (Bitwarden), instead of using the key the controller auto-generates.
- We keep the secrets in Git in sealed (encrypted) form — they are worthless to anyone without the private key — and they are injected into the cluster when the agent is deployed. The sealed-secrets controller, installed cluster-wide, holds the private key and decrypts each SealedSecret into a normal Kubernetes Secret, which the agent then reads as env vars.

## Alternatives considered
- Secret keeper with a long-lived key (Vault / External Secrets Operator with a static credential) → puts a long-lived cluster-reaching credential somewhere, and is more infra than a kind lab needs. ESO + a cloud KMS is the production direction.
- Plain base64 in Git → not encryption; anyone can decode it.
- Let the controller generate its own key → rejected because a cluster rebuild then loses the ability to decrypt everything already committed.

## Consequences
- Bootstrap must load our private key into `kube-system` before the controller starts (the "secret zero" step).
- The private key is now something we must back up and guard; lose it and we lose every secret.
- The SealedSecret lives in the chart for now → move to per-environment overlays when EKS arrives.
- Fail closed: the pod will not start if the secret is missing.
- Rotating a value updates the Secret but does not restart the running pod; a `kubectl rollout restart` is needed to pick it up.
