# CI/CD

Four workflows. All of the heavy lifting lives in reusable workflows from
[`bjj-platform-ci-templates`](https://github.com/ianoflynnautomation/bjj-platform-ci-templates),
pinned to a commit SHA (today `c6b3e1c`, tag `v1.9.0`). Dependabot bumps those
pins weekly. Do not add a fifth workflow: [ADR-0009](adr/0009-chart-ci-is-the-agent-gate.md).

| Workflow | Trigger | Purpose |
|---|---|---|
| [`ci.yml`](../.github/workflows/ci.yml) | `pull_request` + `push` → `main` | Lint, render, schema-validate, policy scan |
| [`release.yml`](../.github/workflows/release.yml) | `push` → `main`, manual | release-please; dispatches publishing |
| [`publish-chart.yml`](../.github/workflows/publish-chart.yml) | `workflow_dispatch` | Package and push one chart to GHCR OCI |
| [`renovate.yaml`](../.github/workflows/renovate.yaml) | schedule | Dependency PRs |

## CI

```mermaid
flowchart LR
    PR["PR or push to main"] --> CHARTS["charts<br>helm-chart-quality.yml"]
    CHARTS -->|"lint all · render umbrella<br>kubeconform"| ART["rendered manifests<br>artifact"]
    ART --> SCORE["score<br>kubernetes-policy-scan.yml"]
    SCORE -->|"kube-score, enforced"| SARIF["security-events"]
```

`charts` and `publish-chart.yml` pin Helm **3.22.2**. The charts are API v2,
so CI stays on Helm 3. `charts` runs `helm lint` across `chart-paths: "."`,
then renders `bjj-platform/artifact` into namespace `bjj-platform-app` with:

```yaml
set-values: |
  bjj-api.api.image.tag=ci
  bjj-frontend.frontend.image.tag=ci
  seeder.enabled=false
```

The seeder is disabled for rendering because it is a Helm hook — see
[ADR-0003](adr/0003-seeder-runs-as-a-helm-hook.md).

Manifests are validated with `kubeconform` against the default schemas plus the
[datree CRDs catalog](https://github.com/datreeio/CRDs-catalog), which is what
lets CRD-typed resources validate without a live cluster.

`score` runs `kube-score` over the rendered output and **fails the job**
(`kube-score-enforce: true`). Critical findings fail the pull request.
Warnings stay in the log. Three checks are ignored:

| Check | Why |
|---|---|
| `container-security-context-user-group-id` | The images run as UID/GID 1000 (API), 101 (frontend), and 999 (MongoDB). kube-score wants both at 10000 or above. Raising them breaks the images. |
| `container-image-pull-policy` | Charts pin image tags and use `IfNotPresent`. |
| `pod-networkpolicy` | NetworkPolicy lives in `bjj-platform-gitops`. CI scores the chart render only. |

The MongoDB pod sets
`kube-score/ignore: container-security-context-readonlyrootfilesystem` because
the data directory and keyfile need a writable root. That annotation is on the
MongoDB pod only, so the API and frontend stay gated on a read-only root.
Trivy, Polaris, and hadolint are off.

Because CI renders the umbrella with `helm dependency build`, a subchart change
is exercised through the umbrella on every PR without needing a release.

## Releasing

```mermaid
flowchart TD
    MERGE["merge to main"] --> RP["release-please"]
    RP -->|"conventional commits"| PRR["release PR<br>chore: release x.y.z"]
    PRR -->|"you merge it"| TAGS["tags: umbrella-v* api-v*<br>web-v* mongodb-v*"]
    TAGS --> DISP["release-dispatch.yml"]
    DISP -->|"one dispatch per tag"| PUBW["publish-chart.yml"]
    PUBW --> RESOLVE["parse-release-tag<br>tag → chart directory"]
    RESOLVE --> PUBLISH["helm-publish-oci.yml<br>checkout AT THE TAG"]
    PUBLISH --> GHCR[("oci://ghcr.io/ianoflynnautomation/&lt;chart&gt;:&lt;version&gt;")]
```

Four independently versioned components, each with its own tag prefix and
changelog:

| Directory | Component | Tag | Release type |
|---|---|---|---|
| `bjj-platform/artifact` | `umbrella` | `umbrella-v${version}` | `helm` |
| `bjj-platform-api/artifact` | `api` | `api-v${version}` | `helm` |
| `bjj-platform-web/artifact` | `web` | `web-v${version}` | `helm` |
| `bjj-platform-mongodb/artifact` | `mongodb` | `mongodb-v${version}` | `helm` |

`bump-minor-pre-major` and `bump-patch-for-minor-pre-major` are both on, so
while charts are pre-1.0 a `feat:` bumps the patch and a breaking change bumps
the minor.

`publish-released` only runs when `releases-created == 'true'` — i.e. when a
release PR is **merged**, not on every push to main.

### Publishing checks out at the tag

`publish-chart.yml` passes `checkout-ref: ${{ inputs.tag }}` and
`expected-version` from the parsed tag. Two consequences:

- The published chart is the source **as of that tag**, including whichever
  subchart versions `helm dependency build` vendors at that commit.
- The version in `Chart.yaml` must match the tag, or the publish fails the
  `expected-version` check rather than pushing a mislabelled artifact.

It is `workflow_dispatch`, so you can **re-publish a tag by hand** — useful
when a push failed transiently. Pass e.g. `umbrella-v0.3.0`. Only tags cut after
the folders were renamed to `bjj-platform*` can be re-published: the workflow
checks out the tag and maps the component to today's folder, which an older tag
does not have. Releases up to `umbrella-v0.2.6`, `api-v0.1.8`, `web-v0.1.8` and
`mongodb-v0.1.6` are already published and are not re-published.

## Renovate

`enabledManagers: ["helmv3"]`, scoped to exactly one file:

```json
"helmv3": {
  "managerFilePatterns": ["/(^|/)bjj-platform/artifact/Chart\\.ya?ml$/"]
}
```

So Renovate's only job here is **bumping the umbrella's dependency pins** when a
subchart releases. It raises that as a `fix:` commit, which makes release-please
cut a new *umbrella* release, which republishes the umbrella chart Flux
consumes. Without that step a subchart release would never reach a cluster —
the umbrella still points at the old version.

The workflow cron is `15 6-20/2 * * 1-5`: every two hours from 06:15 through
20:15 UTC, Monday to Friday. GitHub Actions cron is UTC, so that is 06:15–20:15
Dublin in winter and 07:15–21:15 in summer. `renovate.json` is the second gate
(`after 6am and before 10pm every weekday`, `Europe/Dublin`) and still refuses
a pull request outside that window.

Renovate needs `read:packages` on ghcr.io; the charts are private.

Dependabot is limited to `package-ecosystem: github-actions`. The chart
directories contain no Dockerfiles, so a `docker` ecosystem there has nothing
to update. Renovate does not manage Actions, because `enabledManagers` is
`helmv3` only.

## After a release

Publishing to GHCR does **not** deploy anything. Flux pins an exact tag:

```yaml
# bjj-platform-gitops/kubernetes/apps/base/bjj-platform/app/ocirepository.yaml
ref:
  tag: "0.3.0"
url: oci://ghcr.io/ianoflynnautomation/bjj-platform
```

Rolling out means bumping that tag in `bjj-platform-gitops` and letting Flux
reconcile. See [runbooks/release-a-chart.md](runbooks/release-a-chart.md).

## Common failures

| Symptom | Cause |
|---|---|
| Publish fails on `expected-version` | `Chart.yaml` version and the git tag disagree |
| Release PR never appears | No conventional commit touched that component's directory since its last tag |
| Subchart released but nothing changed in-cluster | The umbrella's dependency pin was not bumped, or the GitOps OCIRepository tag was not moved |
| `helm dependency build` fails locally | A subchart version in `Chart.yaml` does not exist in the sibling directory |
| CI renders but the cluster disagrees | CI renders `values.yaml` only; the cluster's values live in `bjj-platform-gitops` |
| HelmRelease upgrade stuck on MongoDB | StatefulSet `volumeClaimTemplates` immutability — [runbooks/mongodb-statefulset-recovery.md](runbooks/mongodb-statefulset-recovery.md) |
