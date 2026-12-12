# Agent guide — bjj-platform-deploy

Helm charts for BJJ Platform. This repository **produces OCI chart
artifacts; it does not deploy anything.** Flux does, from `bjj-platform-gitops`.

## Read this before you change anything

| If you are touching… | Read first |
|---|---|
| The umbrella's dependencies or `charts/` | [ADR-0001](docs/adr/0001-umbrella-chart-with-local-path-dependencies.md) |
| Publishing or OCI tags | [ADR-0002](docs/adr/0002-distribute-charts-as-oci-artifacts.md) — OCI tags have no `v` |
| The seeder Job | [ADR-0003](docs/adr/0003-seeder-runs-as-a-helm-hook.md) — a failing hook fails the release |
| Chart versions or release tags | [ADR-0004](docs/adr/0004-one-release-line-per-chart.md) — never tag out of band |
| Any `values-*.yaml` | [ADR-0005](docs/adr/0005-environment-values-are-not-the-deployment-source.md) — dev/staging/prod are read by no cluster |
| Anything in the MongoDB StatefulSet | [ADR-0006](docs/adr/0006-mongodb-volumeclaimtemplate-labels.md) — VCTs are immutable |
| MongoDB replica set, keyfile, probes, or any MongoDB URI | [ADR-0008](docs/adr/0008-mongodb-single-node-replica-set.md) — every client needs `directConnection=true` |
| `values.schema.json` | [ADR-0007](docs/adr/0007-values-schema-is-required.md) |
| A workflow, Dependabot, or an agent reviewer | [ADR-0009](docs/adr/0009-chart-ci-is-the-agent-gate.md) — four workflows, no spec reviewer |

Architecture: [docs/architecture.md](docs/architecture.md).
Pipelines: [docs/ci-cd.md](docs/ci-cd.md).
Full index: [docs/README.md](docs/README.md).

## Names

Directory names and chart names are **not** the same. This trips up almost
every change:

| Directory | Chart name |
|---|---|
| `bjj-platform/artifact` | `bjj-platform` (umbrella) |
| `bjj-platform-api/artifact` | `bjj-api` |
| `bjj-platform-web/artifact` | `bjj-frontend` |
| `bjj-platform-mongodb/artifact` | `bjj-mongodb` |

Helm and values keys use **chart** names. release-please, Renovate, and
`publish-chart.yml` use **directories**.

## Hard rules

- **Never `git commit` or `git push`.** Leave changes in the working tree; the
  maintainer commits.
- **Never edit `version:` in a `Chart.yaml` by hand**, and never create a
  release tag manually. Versions move only by merging a release PR. Doing
  otherwise orphans the release line and silently stops a cluster receiving
  updates ([ADR-0004](docs/adr/0004-one-release-line-per-chart.md)).
- **Never add a version-bearing label** (`helm.sh/chart`,
  `app.kubernetes.io/version`) to a `volumeClaimTemplate`. It produces an
  unrecoverable-looking rollback loop on the next chart bump.
- **Never commit `charts/`, `Chart.lock`, or `*.tgz`.** They are build output
  and are gitignored.
- **Never put a secret value in a values file.** Secrets come from Key Vault via
  External Secrets in the GitOps repo; charts reference names only.
- **Do not assume editing `values-prod.yaml` changes production.** It does not.
- **Do not edit only this repo's `values-ephemeral.yaml`** — the operative copy
  is in `bjj-platform-gitops` and the two have drifted. See
  [docs/runbooks/sync-ephemeral-values.md](docs/runbooks/sync-ephemeral-values.md).
- **Do not put an organisation's name, slug, public URL, or contact email in
  chart defaults.** Those fields are empty. Ingress is off. A HelmRelease or
  `values-local.yaml` / `values-ephemeral.yaml` sets them. The API refuses to
  start outside the `local` profile while they are blank.
- **Do not add a workflow** that deploys, publishes `latest`, or reviews a pull
  request with a model. The four workflows in `.github/workflows/` are the
  whole set ([ADR-0009](docs/adr/0009-chart-ci-is-the-agent-gate.md)).
- **Do not add `specs/` or Spec Kit here.** Product behaviour lives in the
  application repository. A decision about these charts is an ADR.

## Conventions

- Charts are pre-1.0. release-please is configured `bump-minor-pre-major`, so a
  `feat:` bumps the patch and a breaking change bumps the minor.
- Conventional commits, and the commit **must touch the component's directory**
  or that component will never release.
- Every top-level values section (`bjj-mongodb`, `bjj-api`, `bjj-frontend`,
  `seeder`) is required by the schema — adding one is a breaking change for
  every consumer.
- Subchart dependencies carry a `condition`, so components can be switched off
  from values. Keep that property when adding one.
- The umbrella `values.yaml` repeats only the keys `values.schema.json`
  requires, plus the seeder. `helm lint` validates that file before subchart
  values merge. Env, probes, ingress, and the replica set stay in the subcharts.

## How an agent changes a chart

1. Read the ADR in the table above for the files you will touch.
2. Edit the chart. A behaviour change that is a new decision gets the next ADR
   from [docs/adr/0000-template.md](docs/adr/0000-template.md), linked from
   [docs/adr/README.md](docs/adr/README.md) and from the table above.
3. Run the lint and template commands below. Fix what they report.
4. Stop. Do not commit, push, tag, or edit `version:` in `Chart.yaml`.
   The maintainer's commit must be conventional and must touch that chart's
   directory, or release-please will not cut a release.

## Commands

```bash
# Vendor subcharts — there is no charts/ in a fresh checkout
helm dependency build bjj-platform/artifact

# Lint everything
helm lint bjj-platform/artifact bjj-platform-api/artifact bjj-platform-web/artifact bjj-platform-mongodb/artifact

# Render the way CI does
helm template bjj-platform bjj-platform/artifact \
  -f bjj-platform/artifact/values.yaml \
  --set bjj-api.api.image.tag=ci \
  --set bjj-frontend.frontend.image.tag=ci \
  --set seeder.enabled=false \
  --namespace bjj-platform-app --debug

# Local install: docs/runbooks/local-install.md
```

## Where things live

```
bjj-platform/artifact/            umbrella chart + seeder hook + values-*.yaml
bjj-platform-{api,web,mongodb}/artifact/   subcharts
docs/adr/                     decisions and their rationale
docs/architecture.md          chart composition and delivery
docs/ci-cd.md                 workflows
docs/runbooks/                release, recovery, local install
docs/diagrams/                architecture.drawio.svg
.github/workflows/            ci, release, publish-chart, renovate — no others
```

Two things in the tree are dead: `manifests/` is nine **empty** files from the
initial commit, and `scripts/deploy.sh` is the pre-GitOps manual deploy helper.
Neither is used by anything.

## Related repositories

`bjj-platform` (application code and container images) · `bjj-platform-gitops` (Flux;
owns the live values and the chart version pin) ·
`bjj-platform-terraform-azurerm-aks` (cluster, identities, Key Vault) ·
`bjj-platform-ci-templates` (the reusable workflows this CI calls).

A template change reaching production takes three steps: release the chart
here, bump the `OCIRepository` tag in `bjj-platform-gitops`, let Flux reconcile. See
[docs/runbooks/release-a-chart.md](docs/runbooks/release-a-chart.md).
