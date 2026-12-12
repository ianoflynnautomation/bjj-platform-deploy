# ADR-0009: Chart CI is the agent gate; this repo does not run a spec reviewer

- **Status:** Accepted
- **Date:** 2026-12-12
- **Applies to:** `.github/workflows/ci.yml`, `.github/workflows/release.yml`, `.github/workflows/publish-chart.yml`, `.github/workflows/renovate.yaml`, `AGENTS.md`

## Context

The application repository records product behaviour in `specs/` and runs
advisory agent reviewers (`spec-review`, `schema-drift`) compiled from
Markdown. Those reviewers read product specs and database contracts. They are
kept off the required check list so an external model outage cannot block a
merge.

This repository publishes Helm charts. It has no product spec and no database
contract. Its four workflows already form a closed loop: lint and render on
the pull request, release-please on `main`, publish the OCI chart, Renovate
bumps the umbrella pin. A fifth workflow that deploys, or an agent that
comments on chart YAML, would duplicate Flux or the app repo's reviewers.

## Decision

**The four workflows stay, and nothing else is added to `.github/workflows/`
unless it verifies a chart or cuts a release.** Reusable workflows and actions
from `bjj-platform-ci-templates` are pinned to a commit SHA. Dependabot bumps
those pins. Renovate's only job is the umbrella's `file://` dependency pins.

An agent changes a chart by reading the ADR for that area, editing, and running
the `helm lint` and `helm template` commands in `AGENTS.md`. A new decision is
a new ADR in this folder. Product behaviour stays in the application
repository's `specs/`. This repo does not gain a `specs/` tree, a Spec Kit
directory, or a GitHub Agentic Workflow.

## Consequences

- A chart change is gated by `helm lint` on Helm 3.22.2, schema validation,
  kubeconform, and an enforced kube-score. Those run without an API key.
  kube-score ignores three checks that contradict the image users,
  `IfNotPresent` with pinned tags, and GitOps-owned NetworkPolicy. See
  [ci-cd.md](../ci-cd.md).
- An agent cannot "helpfully" add a deploy workflow. Publishing still does not
  deploy. Flux does, from `bjj-platform-gitops`.
- Copying `spec-review` here would review nothing this repo owns, and putting
  it on the required check would let an external outage block a chart release.
- SHA pins stop a retag of `v1` from changing CI between Dependabot runs.

## Alternatives considered

- **Delete Renovate and let Dependabot bump Helm dependencies.** Dependabot
  does not understand `file://` subchart pins. Without Renovate's `fix:` bump,
  a subchart release never reaches the umbrella Flux installs.
- **Delete `publish-chart.yml` and publish inside `release.yml`.** The dispatch
  is how one release PR that cuts several tags publishes each chart, and how a
  failed push is retried for one tag.
- **Adopt the application repo's agentic workflows.** Rejected for the reason
  in the decision. Revisit only if this repo grows a living contract those
  reviewers can read, and then keep the job advisory.
