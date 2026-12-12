# Architecture

Helm charts for BJJ Platform. This repository produces **OCI chart
artifacts**; it does not deploy them. Flux does, from `bjj-platform-gitops`.

## Chart composition

One umbrella chart composes three subcharts. Note that the **directory names
and chart names differ** — the directory carries the `bjj-platform-` prefix, the
chart does not:

| Directory | Chart name | Version | Contents |
|---|---|---|---|
| `bjj-platform/artifact/` | `bjj-platform` | 0.3.0, the first release under this name | Umbrella + seeder Job |
| `bjj-platform-api/artifact/` | `bjj-api` | 0.1.8 | Java 25 / Spring Boot API |
| `bjj-platform-web/artifact/` | `bjj-frontend` | 0.1.8 | React SPA behind Caddy |
| `bjj-platform-mongodb/artifact/` | `bjj-mongodb` | 0.1.6 | MongoDB 8.2 |

`helm` sees chart names; `release-please`, `renovate`, and the publish workflow
see directories. Both appear throughout the tooling, and conflating them is the
most common source of confusion here.

### Dependencies are local paths

```yaml
# bjj-platform/artifact/Chart.yaml
dependencies:
  - name: bjj-mongodb
    version: "0.1.6"
    repository: "file://../../bjj-platform-mongodb/artifact"
    condition: bjj-mongodb.mongodb.enabled
  - name: bjj-api        # file://../../bjj-platform-api/artifact
  - name: bjj-frontend   # file://../../bjj-platform-web/artifact
```

`charts/*.tgz` and `Chart.lock` are **gitignored**. They are build output —
`helm dependency build` vendors whatever subchart source is committed at the
moment it runs. At release time that is the source at the release tag.

See [ADR-0001](adr/0001-umbrella-chart-with-local-path-dependencies.md).

## Delivery chain

```mermaid
flowchart LR
    SRC["Chart source<br>this repo, main"] --> RP["release-please<br>release.yml"]
    RP -->|"merge release PR<br>tags umbrella-v* api-v* …"| TAG["Git tag"]
    TAG -->|"auto-dispatch"| PUB["publish-chart.yml"]
    PUB -->|"helm package + push<br>at the tag"| OCI[("oci://ghcr.io/…<br>bjj-platform · bjj-api<br>bjj-frontend · bjj-mongodb")]
    OCI --> FLUX["Flux OCIRepository<br>bjj-platform-gitops"]
    FLUX --> HR["HelmRelease<br>ns bjj-platform-app"]
    HR --> K8S["AKS"]
```

The OCI tag is the **chart version without the `v`** — git tag `umbrella-v0.3.0`
publishes `oci://ghcr.io/ianoflynnautomation/bjj-platform:0.3.0`. Releases up to
`umbrella-v0.2.6` were published as `bjj-eire` and stay in the registry under that name.

`bjj-platform-gitops` pins the umbrella release in
`kubernetes/apps/base/bjj-platform/app/ocirepository.yaml`, which matches
`.release-please-manifest.json`. Those two numbers moving apart is the failure
described in
[ADR-0004](adr/0004-one-release-line-per-chart.md).

## Values: what is actually used

This is the part most likely to mislead. The repository ships six values files;
**the deployed clusters use almost none of them.**

| File | Consumed by | Status |
|---|---|---|
| `values.yaml` | Every render — seeder only; component defaults come from the subcharts | **Live** |
| `values-ephemeral.yaml` | Preview environments, via a copy in `bjj-platform-gitops` | **Live** (see the drift warning below) |
| `values-local.yaml` | `helm install` on minikube / kind | Local only |
| `values-dev.yaml` | — | **Legacy** |
| `values-staging.yaml` | — | **Legacy** |
| `values-prod.yaml` | — | **Legacy** |
| `values-observability.yaml` | `observability/install.sh` | Standalone helper |

Dev, staging, and prod values are **not read by any cluster.** `bjj-platform-gitops`
inlines its own `values:` block in the HelmRelease and never references these
files. They survive from the pre-GitOps era, when this repository deployed with
`helm upgrade` and a kubeconfig.

The clearest evidence: they configure an **nginx Ingress** with
`nginx.ingress.kubernetes.io/*` annotations on `api.dev.bjjeire.com` and
friends. The cluster runs Istio ambient with Gateway API — `bjj-platform-gitops`
sets `ingress.enabled: false` for both api and frontend and supplies its own
`httproute.yaml`. There is no `kind: Ingress` anywhere in the GitOps repo.

The chart default is the same: `ingress.enabled` is false on the API and
frontend subcharts. `values-local.yaml` is what turns the nginx Ingress on.
See [ADR-0005](adr/0005-environment-values-are-not-the-deployment-source.md).

Organisation identity is empty in the subchart defaults (slug, name, public
URL, contact email, and the frontend's `APP_URL` / `APP_ORGANISATION_NAME` /
`APP_CONTACT_EMAIL`). A HelmRelease sets them per organisation. Outside the
`local` profile the API refuses to start while they are blank. `values-local.yaml`
and `values-ephemeral.yaml` set the first organisation's placeholder, because
those installs run that organisation's data. The umbrella `values.yaml` repeats
only the keys `values.schema.json` requires (`helm lint` validates that file
on its own) plus the seeder. Env, ingress, probes, and the replica set stay
in the subcharts.

### `values-ephemeral.yaml` exists twice and has drifted

The file here carries the comment *"This file is the source of truth; gitops
and tests copies must match it."* They do not match. The copy the cluster
actually uses is:

```
bjj-platform-gitops/kubernetes/apps/base/bjj-platform-preview/controller/values-ephemeral.yaml
```

loaded as the `bjj-platform-ephemeral-values` ConfigMap via `configMapGenerator`.

Differences as of this writing — the GitOps copy is the one that runs:

| Setting | This repo | GitOps (live) |
|---|---|---|
| api / frontend `replicaCount` | 1 | 2 |
| api / frontend cpu requests | 100m | 50m |
| frontend `sysctls: net.ipv4.ip_unprivileged_port_start=0` | absent | **present** |
| `imagePullSecrets: ghcr-pull-secret` | absent | **present** |

The two functional ones matter: without the sysctl the Caddy frontend cannot
bind port 80 as a non-root user, and without the pull secret the private GHCR
images cannot be pulled. **Editing only this copy changes nothing.** See
[runbooks/sync-ephemeral-values.md](runbooks/sync-ephemeral-values.md).

`values-ephemeral.yaml` also sets the preview organisation's slug, name, public
URL, and contact email. The GitOps copy must gain those keys before the next
umbrella release, or a preview API will refuse to start on the empty chart
default.

## The seeder

The umbrella adds one template of its own: `templates/seeder-job.yaml`, a Helm
hook that loads seed data into MongoDB.

- `helm.sh/hook: {{ .Values.seeder.hookPolicy }}` — `post-install` by default
- `hook-weight: -5` for the ServiceAccount, `0` for the Job
- `hook-delete-policy: before-hook-creation,hook-succeeded`
- `restartPolicy: Never`, `backoffLimit: 1`

Default is `seeder.enabled: false`. Dev and ephemeral enable it with
`dataset: "test"`.

**A failing hook fails the release.** Because it is a hook rather than a plain
Job, a seeder that cannot run takes the whole HelmRelease down with it — which
is why it is disabled wherever a matching seeder image does not exist. See
[ADR-0003](adr/0003-seeder-runs-as-a-helm-hook.md).

## Schema validation

`values.schema.json` requires all four top-level keys — `bjj-mongodb`,
`bjj-api`, `bjj-frontend`, `seeder`. `helm template` and `helm install` enforce
it, so a values file that drops a section fails fast rather than rendering a
partial release.

## Repository boundaries

| Repository | Owns |
|---|---|
| **bjj-platform-deploy** (this repo) | Helm charts and their OCI artifacts |
| [bjj-platform](https://github.com/ianoflynnautomation/bjj-platform) | Application code and the container images these charts reference |
| [bjj-platform-gitops](https://github.com/ianoflynnautomation/bjj-platform-gitops) | Flux resources that consume the charts; owns the live values |
| [bjj-platform-terraform-azurerm-aks](https://github.com/ianoflynnautomation/bjj-platform-terraform-azurerm-aks) | Cluster, identities, Key Vault |
| [bjj-platform-ci-templates](https://github.com/ianoflynnautomation/bjj-platform-ci-templates) | Reusable workflows this repo's CI calls |

A template change reaching production takes three steps: release a chart here,
bump the OCIRepository tag in `bjj-platform-gitops`, let Flux reconcile.

## Dead weight

Two things in the tree are not used by anything:

- **`manifests/`** — nine **empty** files from the initial commit (2025-10-29),
  never touched since.
- **`scripts/deploy.sh`** — the manual `kubectl`/`helm upgrade` deploy helper
  from before GitOps. It still works against a local cluster, but it is not how
  any environment is deployed.

## Where to go next

- [ci-cd.md](ci-cd.md) — CI, release-please, and chart publishing
- [adr/](adr/) — why it is built this way
- [runbooks/](runbooks/) — releasing, rolling back, and the MongoDB recovery procedure
