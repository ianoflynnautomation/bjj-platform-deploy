# Release a chart

> A cluster that has not moved yet still uses the old names. See [the runbooks index](README.md).

Publishing a chart does **not** deploy it. Getting a template change into a
cluster is three steps across two repositories.

## 1. Merge the change here

Use a conventional commit that touches the chart's own directory:

| Change | Commit must touch |
|---|---|
| API template | `bjj-platform-api/artifact/**` |
| Frontend template | `bjj-platform-web/artifact/**` |
| MongoDB template | `bjj-platform-mongodb/artifact/**` |
| Umbrella / seeder / values | `bjj-platform/artifact/**` |

`feat:` and `fix:` produce a release; `chore:` and `ci:` do not. A commit that
touches nothing under a component's directory will never release that component
([ADR-0004](../adr/0004-one-release-line-per-chart.md)).

CI renders the umbrella on the pull request, so a subchart change is validated
before any release exists.

## 2. Merge the release PR

release-please opens `chore: release <version>`. Merging it:

- bumps `version:` in the chart's `Chart.yaml`
- updates that chart's `CHANGELOG.md`
- creates the tag (`umbrella-v0.2.4`, `api-v0.1.8`, …)
- auto-dispatches `publish-chart.yml`, which packages **at the tag** and pushes
  to `oci://ghcr.io/ianoflynnautomation/<chart>:<version>`

Verify the artifact exists before moving on. The OCI tag has **no `v`**:
`umbrella-v0.3.0` → `bjj-platform:0.3.0`.

### If you released a subchart

The umbrella still pins the old subchart version, so nothing has changed for
any consumer. Renovate opens a `fix:` PR bumping the dependency in
`bjj-platform/artifact/Chart.yaml`. Merge it, then merge the umbrella release PR it
produces, and you have a new umbrella.

To do it by hand: bump `dependencies[].version` in the umbrella's `Chart.yaml`
with a `fix:` commit, and let release-please cut the umbrella release.

## 3. Move the pin in `bjj-platform-gitops`

```yaml
# kubernetes/apps/base/bjj-platform/app/ocirepository.yaml
ref:
  tag: "0.3.1"        # was 0.3.0 — no "v"
```

Open a PR there, merge it, and Flux reconciles on its 5-minute interval.

```bash
flux reconcile source oci bjj-platform -n bjj-platform-app
flux reconcile helmrelease bjj-platform -n bjj-platform-app --with-source
flux get hr -n bjj-platform-app
```

Promotion is dev → staging → prod, one pin at a time.

## Health check

`.release-please-manifest.json` here and the `OCIRepository` tag in
`bjj-platform-gitops` should be reconcilable at a glance. If the GitOps pin names a
version this manifest has never produced, the release line has orphaned —
[ADR-0004](../adr/0004-one-release-line-per-chart.md).

## Re-publishing

`publish-chart.yml` is `workflow_dispatch`. If a push failed transiently, run it
again with the same tag (`umbrella-v0.3.0`). It re-checks out at the tag and
re-verifies the version, so it cannot publish something different by accident.
Only tags cut after the folders were renamed to `bjj-platform*` can be
re-published; see [ci-cd.md](../ci-cd.md#publishing-checks-out-at-the-tag).

## Rollback

Move the GitOps pin back to the previous version and let Flux reconcile. That is
the whole procedure — charts are immutable artifacts, so the old version is
still there. Rolling back past 0.3.0, the first release named `bjj-platform`,
also means setting the `OCIRepository` `url:` back to the old package, because
releases up to 0.2.6 were published as `bjj-eire` and the new package has no
such versions.

Do not delete or overwrite a published OCI tag. If a release is bad, release a
new version forward.

Break-glass, when Flux itself is the problem:

```bash
flux suspend helmrelease bjj-platform -n bjj-platform-app
# investigate
flux resume helmrelease bjj-platform -n bjj-platform-app
```
