# `scripts/`

Deploys the **single `bjj-platform` umbrella release** from `bjj-platform/artifact`.
The umbrella pulls in `bjj-mongodb`, `bjj-api` and `bjj-frontend` as `file://`
subchart dependencies, plus the seeder hook Job.

> **These are local-cluster convenience wrappers.** `dev`, `staging` and `prod`
> are reconciled by Flux from the `bjj-platform-gitops` repo. Running these against
> those clusters fights the reconciler — the scripts warn and prompt first.
> See `docs/architecture.md`.

## Quick start

```bash
./scripts/deploy-local.sh
```

## Layout

| File                 | Purpose                                                        |
| -------------------- | -------------------------------------------------------------- |
| `deploy-local.sh`    | Deploy with the `values-local.yaml` overlay — the supported path |
| `deploy-dev.sh`      | Deploy with `values-dev.yaml` (Flux-owned — prompts first)      |
| `deploy-staging.sh`  | Deploy with `values-staging.yaml` (Flux-owned — prompts first)  |
| `deploy-prod.sh`     | Deploy with `values-prod.yaml` (Flux-owned — prompts first)     |
| `deploy.sh`          | Orchestrator — wires the modules together and runs the steps    |
| `lib/log.sh`         | Colours and logging helpers                                     |
| `lib/config.sh`      | Paths, defaults, argument parsing                               |
| `lib/preflight.sh`   | Tool/chart/cluster checks, dependencies, release state          |
| `lib/cluster.sh`     | Minikube bring-up, namespace, `/etc/hosts`                      |
| `lib/secrets.sh`     | Local TLS certificate + Kubernetes secrets                      |
| `lib/ingress.sh`     | NGINX ingress controller                                        |
| `lib/mongodb.sh`     | StatefulSet `volumeClaimTemplates` preflight                    |
| `lib/release.sh`     | Helm argument assembly, the upgrade, the summary                |

The `deploy-<env>.sh` wrappers are three lines each: they preset `--env` and
forward every other argument to `deploy.sh`, so **all options below work on
the wrappers too**. Files in `lib/` are sourced, never executed directly.

```bash
./scripts/deploy-local.sh --dry-run --skip-seeder    # same as
./scripts/deploy.sh --env local --dry-run --skip-seeder
```

## Options

| Option                         | Default       | Effect                                                             |
| ------------------------------ | ------------- | ------------------------------------------------------------------ |
| `--env <local\|dev\|staging\|prod>` | `local`   | Selects the `values-<env>.yaml` overlay                            |
| `--namespace <name>`           | `bjj-platform-app` | Target namespace                                                   |
| `--release <name>`             | `bjj-platform`    | Helm release name                                                  |
| `--skip-mongodb`               | off           | `--set bjj-mongodb.mongodb.enabled=false`                          |
| `--skip-api`                   | off           | `--set bjj-api.api.enabled=false`                                  |
| `--skip-frontend`              | off           | `--set bjj-frontend.frontend.enabled=false`                        |
| `--skip-seeder`                | off           | `--set seeder.enabled=false`                                       |
| `--skip-ingress`               | off           | Leaves the NGINX ingress controller alone                          |
| `--skip-secrets`               | off           | Leaves secrets alone                                               |
| `--image-tag <tag>`            | chart default | Overrides the api **and** frontend image tags                      |
| `--update-deps`                | off           | `helm dependency update` before deploying                          |
| `--repair-mongodb-sts`         | off           | Recreates the MongoDB StatefulSet on VCT drift (see below)         |
| `--update-hosts`               | off           | Writes `app/api.bjj.local` to `/etc/hosts` (sudo; Linux only)      |
| `--certs-dir <path>`           | `../certs/local-certs` | Where the local TLS cert/key live                         |
| `--dry-run`                    | off           | Renders and validates, changes nothing                             |
| `-h`, `--help`                 | —             | Usage                                                              |

`values.yaml` is **always** passed as the base, with the environment overlay on
top. `values.schema.json` requires all four top-level sections
(`bjj-mongodb`, `bjj-api`, `bjj-frontend`, `seeder`), so an overlay alone will
not validate.

## Common commands

```bash
# Full local deploy
./scripts/deploy-local.sh

# See exactly what would change, touch nothing
./scripts/deploy-local.sh --dry-run

# Redeploy chart/values changes, skip the seeder (faster)
./scripts/deploy-local.sh --skip-seeder

# Frontend-only iteration: API and MongoDB left untouched
./scripts/deploy-local.sh --skip-mongodb --skip-api --skip-seeder

# Deploy a specific image tag for api + frontend
./scripts/deploy-local.sh --image-tag local

# Ingress controller and secrets already in place
./scripts/deploy-local.sh --skip-ingress --skip-secrets

# After editing Chart.yaml dependency pins
./scripts/deploy-local.sh --update-deps

# Unblock a release stuck on the MongoDB StatefulSet
./scripts/deploy-local.sh --repair-mongodb-sts

# Deploy into a throwaway namespace
./scripts/deploy-local.sh --namespace bjj-platform-scratch --release bjj-scratch
```

## What a deploy does, in order

| # | Step | Module |
| - | ---- | ------ |
| 1 | **Prerequisites** — `kubectl`, `helm`, chart + overlay exist, cluster reachable | `lib/preflight.sh` |
| 2 | **Dependencies** — `helm dependency build` when `charts/` is empty (`charts/` and `Chart.lock` are gitignored, so a fresh clone needs this) | `lib/preflight.sh` |
| 3 | **Minikube** — starts it if it isn't running (`local` only) | `lib/cluster.sh` |
| 4 | **Namespace** — creates and labels it | `lib/cluster.sh` |
| 5 | **Secrets** — `bjj-mongodb-root-password` and the `bjj-tls-secret` TLS pair, generating a self-signed cert if none is found (`local` only) | `lib/secrets.sh` |
| 6 | **Ingress controller** — installs/upgrades `ingress-nginx` | `lib/ingress.sh` |
| 7 | **Release state** — refuses to run against a `pending-*` release | `lib/preflight.sh` |
| 8 | **MongoDB preflight** — detects `volumeClaimTemplates` drift (below) | `lib/mongodb.sh` |
| 9 | **Deploy** — `helm upgrade --install --wait --timeout 10m` | `lib/release.sh` |
| 10 | **Summary** — access instructions and follow-up commands | `lib/release.sh` |

Steps 1–2 are read-only, so a misconfigured run fails before anything on the
cluster changes. Steps 7–8 abort with the specific remedy rather than letting
Helm produce a cryptic error.

---

## Two things that will bite you

### 1. A rebuilt image does **not** redeploy on its own

`values-local.yaml` pins the image tags to `local` with
`pullPolicy: Never`. Rebuilding `bjj-frontend:local` leaves the Deployment spec
byte-identical, so `helm upgrade` correctly decides there is nothing to do and
**the pod keeps running the old image**.

After rebuilding an image, restart the workload explicitly:

```bash
kubectl rollout restart deployment/bjj-frontend --namespace bjj-platform-app
kubectl rollout restart deployment/bjj-api      --namespace bjj-platform-app
```

Confirm the running pod actually picked it up — compare the image IDs:

```bash
kubectl get pod -n bjj-platform-app -l app.kubernetes.io/component=frontend \
  -o jsonpath='{.items[*].status.containerStatuses[0].imageID}{"\n"}'

eval $(minikube docker-env)
docker images --no-trunc --format '{{.Repository}}:{{.Tag}} {{.ID}}' | grep bjj-frontend
```

Image build instructions live in
[`bjj-platform/artifact/LOCAL_DEVELOPMENT.md`](../bjj-platform/artifact/LOCAL_DEVELOPMENT.md)
§7. With the `docker` driver **and** the `docker` runtime, building through
`eval $(minikube docker-env)` writes straight into the node's daemon — no load
step, no manifest-list pitfall, and the layer cache still works:

```bash
eval $(minikube docker-env)
docker build --provenance=false --output type=docker \
  --file src/bjjeire-app/Dockerfile --tag bjj-frontend:local .
```

Check your driver/runtime with `minikube profile list`.

### 2. MongoDB `volumeClaimTemplates` are immutable

A StatefulSet's `volumeClaimTemplates` cannot be changed after creation. The
mongodb subchart stamps `helm.sh/chart` and `app.kubernetes.io/version` labels
onto its VCT, so **any subchart version bump changes them** and every later
upgrade fails with:

```
StatefulSet.apps "bjj-mongodb" is invalid: spec: Forbidden:
updates to statefulset spec for fields other than 'replicas', 'ordinals',
'template', 'updateStrategy', 'revisionHistoryLimit',
'persistentVolumeClaimRetentionPolicy' and 'minReadySeconds' are forbidden
```

The script's preflight catches this before Helm does. Fix it by recreating the
StatefulSet — `--cascade=orphan` leaves the running pod **and the PVC** in
place, and the new StatefulSet re-adopts the pod by selector:

```bash
./scripts/deploy-local.sh --repair-mongodb-sts
```

or manually:

```bash
kubectl delete statefulset bjj-mongodb -n bjj-platform-app --cascade=orphan
```

**Your data is retained** — deleting a StatefulSet never deletes PVCs created
from its `volumeClaimTemplates`. Verify before and after:

```bash
kubectl get pvc -n bjj-platform-app   # mongodb-data-bjj-mongodb-0 stays Bound
```

Note that the pod *will* be rolled afterwards if the pod template also changed
(e.g. a MongoDB image bump), which is expected.

---

## Accessing the app locally

On **macOS with the Docker driver**, the Minikube IP lives on Docker's private
network and is not routable from the host — `https://app.bjj.local` will hang
and time out. Use a port-forward:

```bash
kubectl port-forward --namespace bjj-platform-app service/bjj-frontend 8080:80
```

- Frontend — <http://localhost:8080>
- Health — <http://localhost:8080/health>
- API through the frontend proxy — <http://localhost:8080/api>

Direct ingress access (and therefore `--update-hosts`) only works on Linux, or
with a driver that exposes its network to the host. Full detail in
[`LOCAL_DEVELOPMENT.md`](../bjj-platform/artifact/LOCAL_DEVELOPMENT.md) §6.

---

## Troubleshooting

```bash
helm status bjj-platform  --namespace bjj-platform-app
helm history bjj-platform --namespace bjj-platform-app
helm get values bjj-platform --namespace bjj-platform-app

kubectl get pods,svc,ingress --namespace bjj-platform-app
kubectl logs --namespace bjj-platform-app deployment/bjj-api --tail=200
kubectl logs --namespace bjj-platform-app -l app.kubernetes.io/component=seeder
```

| Symptom | Cause / fix |
| --- | --- |
| `ErrImageNeverPull` | The `:local` image isn't in the node's runtime. Rebuild via `minikube docker-env`. |
| Pod runs stale code after a redeploy | You rebuilt but didn't `kubectl rollout restart` — see above. |
| `Forbidden: updates to statefulset spec...` | MongoDB VCT drift — use `--repair-mongodb-sts`. |
| `another operation ... in progress` | Release stuck `pending-*`: `helm rollback bjj-platform -n bjj-platform-app`. |
| Release stuck `failed` | `helm upgrade` retries from it; the script warns but proceeds. |
| `app.bjj.local` times out | Expected on macOS/Docker driver — port-forward instead. |
| Ingress 404 | Check the ingress controller and, on Linux, `/etc/hosts`. |
| Seeder hook fails the release | A failed hook Job fails the whole release. Check seeder logs, or `--skip-seeder`. |
| Acceptance suite 429s | Confirm `RATE_LIMIT_ENABLED=false` — see `LOCAL_DEVELOPMENT.md` §6. |
