# Local Kubernetes Development

This guide deploys the BJJ Platform umbrella Helm chart to Minikube using the
local overrides in `values-local.yaml`.

## Prerequisites

- Docker Desktop
- Minikube
- kubectl
- Helm 3
- OpenSSL

The local deployment expects these images:

- `bjj-api:local`
- `bjj-frontend:local`
- `bjj-seeder:local`

Local Kubernetes runs in read-only mode and does not require real Microsoft
Entra ID credentials. `values-local.yaml` supplies non-secret dummy identifiers
because the current API authentication middleware cannot initialize with an
empty client ID. These values cannot authenticate against a real tenant.

The commands below assume the application and deployment repositories are
cloned under the same parent directory:

```text
workspace/
├── bjj-platform/
└── bjj-platform-deploy/
```

From that parent directory, set reusable repository paths:

```bash
export APP_REPO="$PWD/bjj-platform"
export DEPLOY_REPO="$PWD/bjj-platform-deploy"
```

## 1. Start Minikube

```bash
minikube start \
  --driver=docker \
  --cpus=4 \
  --memory=6144 \
  --disk-size=30g

kubectl config use-context minikube
kubectl config current-context
```

Confirm that the current context is `minikube` before continuing. This is
especially important when an AKS context is also configured.

Enable the local ingress controller and metrics API:

```bash
minikube addons enable ingress
minikube addons enable metrics-server
kubectl rollout status deployment/ingress-nginx-controller \
  --namespace ingress-nginx \
  --timeout=5m
```

## 2. Build and Load Local Images

Build each image from its application source repository:

```bash
APP_REPO="$HOME/Sources/bjjeire-java"
DEPLOY_REPO="$HOME/Sources/bjjeire-deploy"
```

> **Build contexts differ per image — copy them exactly.** The API `Dockerfile`
> copies `pom.xml`, `config`, and `src` as bare paths, so its context is the
> Maven module directory `src/bjjeire-api`. The frontend and seeder Dockerfiles
> copy repo-root-relative paths (`src/bjjeire-app/`, `seeder/data`), so their
> context is `$APP_REPO`. These match the contexts used by the application
> repository's `.github/workflows/build-push-ghcr.yml` and `release.yml`.
> This chart repository does not build images. Passing `$APP_REPO`
> to the API build fails with
> `failed to compute cache key: "/config": not found` — the root `pom.xml` is
> only the aggregator and there is no `config/` beside it.

```bash
docker build \
  --file "$APP_REPO/src/bjjeire-api/Dockerfile" \
  --tag bjj-api:local \
  "$APP_REPO/src/bjjeire-api"

docker build \
  --file "$APP_REPO/src/bjjeire-app/Dockerfile" \
  --tag bjj-frontend:local \
  --build-arg VITE_APP_APP_URL=http://localhost:8080 \
  --build-arg VITE_APP_MSAL_CLIENT_ID= \
  --build-arg VITE_APP_MSAL_API_SCOPE= \
  "$APP_REPO"

docker build \
  --file "$APP_REPO/src/bjjeire-api/seeder.Dockerfile" \
  --tag bjj-seeder:local \
  "$APP_REPO"
```

The API context has no `.dockerignore` of its own (the root one does not apply),
so a local `src/bjjeire-api/target/` directory is uploaded with every build. Run
`mvn clean` in that module, or add a `.dockerignore` there containing `target/`,
to keep the context small.

The frontend currently continues in anonymous mode when MSAL initialization
fails. For local `npm` development, use blank `VITE_APP_MSAL_CLIENT_ID`,
`VITE_APP_MSAL_AUTHORITY`, and `VITE_APP_MSAL_API_SCOPE` values. The supported
tenant variable is `VITE_APP_MSAL_AUTHORITY` (a full authority URL such as
`https://login.microsoftonline.com/<tenant-id>`); `VITE_APP_MSAL_TENANT_ID` is
obsolete in the current frontend source — see `src/config/env.ts`.

`VITE_APP_APP_URL` must contain a valid URL at image build time. An empty value
prevents the React application from mounting and leaves only the page
background visible.

Load the images into Minikube:

```bash
minikube image load bjj-api:local
minikube image load bjj-frontend:local
minikube image load bjj-seeder:local
minikube image ls | grep 'bjj-'
```

`values-local.yaml` uses `imagePullPolicy: Never`, so all three images must exist
inside Minikube before the workloads start.

## 3. Create Local Secrets

Create the application namespace and MongoDB password:

```bash
kubectl create namespace bjj-platform-app --dry-run=client -o yaml \
  | kubectl apply -f -

kubectl create secret generic bjj-mongodb-root-password \
  --namespace bjj-platform-app \
  --from-literal=mongodb-password='local-dev-password' \
  --dry-run=client -o yaml \
  | kubectl apply -f -
```

Create a self-signed certificate for the local ingress hosts:

```bash
openssl req -x509 -nodes -newkey rsa:2048 \
  -keyout /tmp/bjj-local.key \
  -out /tmp/bjj-local.crt \
  -days 365 \
  -subj '/CN=app.bjj.local' \
  -addext 'subjectAltName=DNS:app.bjj.local,DNS:api.bjj.local'

kubectl create secret tls bjj-tls-secret \
  --namespace bjj-platform-app \
  --cert=/tmp/bjj-local.crt \
  --key=/tmp/bjj-local.key \
  --dry-run=client -o yaml \
  | kubectl apply -f -
```

The browser will warn about this self-signed certificate. Use `mkcert` instead
when a locally trusted certificate is required.

## 4. Validate the Chart

Run these commands from this directory:

```bash
cd "$DEPLOY_REPO/bjj-platform/artifact"

# Subcharts are pulled from GHCR OCI (private), so log in first.
# Use a GitHub PAT with read:packages as the password.
echo "$GHCR_PAT" | helm registry login ghcr.io --username "$GITHUB_USER" --password-stdin

helm dependency build .
helm lint . -f values.yaml -f values-local.yaml

helm template bjj-platform . \
  --namespace bjj-platform-app \
  -f values.yaml \
  -f values-local.yaml \
  --set-string bjj-api.secrets.mongodbRootPassword.value=bG9jYWwtZGV2LXBhc3N3b3Jk \
  --set-string bjj-mongodb.secrets.mongodbRootPassword.value=bG9jYWwtZGV2LXBhc3N3b3Jk \
  > /tmp/bjj-platform-rendered.yaml
```

The validation overrides contain the base64 representation of
`local-dev-password`. They are required because client-only `helm template`
does not reliably resolve existing cluster secrets.

## 5. Deploy

```bash
helm upgrade --install bjj-platform . \
  --namespace bjj-platform-app \
  --create-namespace \
  -f values.yaml \
  -f values-local.yaml \
  --wait \
  --timeout 10m
```

Verify the release:

```bash
helm status bjj-platform --namespace bjj-platform-app
kubectl get pods,services,ingresses,pvc --namespace bjj-platform-app
kubectl get events --namespace bjj-platform-app --sort-by=.lastTimestamp
```

## 6. Access the Application

### macOS with the Docker driver

The Minikube IP shown by ingress is normally inside Docker's private network
and may not be reachable directly from macOS. Use port forwarding:

```bash
kubectl port-forward --namespace bjj-platform-app service/bjj-frontend 8080:80
```

Keep that terminal running and open:

- Frontend: `http://localhost:8080`
- Frontend health: `http://localhost:8080/health`
- API through the frontend proxy: `http://localhost:8080/api`

This is the recommended access method for this chart on macOS with the Docker
driver.

### Run the acceptance suite against this deployment

With the port-forward above active, run the Playwright suite from the
`bjj-platform-tests` repository:

```bash
APP_ENV=local \
BASE_URL=http://127.0.0.1:8080 \
API_URL=http://127.0.0.1:8080 \
npm run test:smoke
```

Local runs stop on the first failure by design; see that repository's
`CLAUDE.md` for the full command matrix.

#### The API rate limit must be off (or raised) for the full suite

`values-local.yaml` sets `RATE_LIMIT_ENABLED: "false"`, so a cluster deployed by
following this guide is already correct. Verify it before blaming the tests:

```bash
kubectl get configmap bjj-api --namespace bjj-platform-app \
  -o jsonpath='{.data.RATE_LIMIT_ENABLED}/{.data.RATE_LIMIT_PERMIT_LIMIT}{"\n"}'
```

A Minikube deployed with `values-dev.yaml` or `values-ephemeral.yaml` instead
runs a limit of 30 requests per 10 seconds. That cannot sustain the acceptance
suite: `kubectl port-forward` makes every Playwright worker share a single
per-IP bucket, so the full run 429s within seconds even at `--workers=2`. The
failures are badly misleading — the API specs fail with a bare 429, but the UI
specs fail somewhere else entirely, because the frontend's feature flags are
fail-closed and a 429 on `/api/v1/featureflag` silently redirects every feature
route to `/about`.

To fix a cluster that is already running with rate limiting on, either redeploy
with `values-local.yaml`, or patch the live release (this is reverted by the
next `helm upgrade`):

```bash
kubectl patch configmap bjj-api --namespace bjj-platform-app --type merge \
  --patch '{"data":{"RATE_LIMIT_PERMIT_LIMIT":"500"}}'
kubectl rollout restart deployment/bjj-api --namespace bjj-platform-app
```

500 matches the value the GitOps ephemeral preview environment uses for exactly
this reason. With it applied, the full acceptance config passes 147/147.

### Direct ingress access

On Linux, or with a Minikube driver that exposes its network to the host, get
the Minikube IP:

```bash
minikube ip
```

Add the returned IP to `/etc/hosts`:

```text
<minikube-ip> app.bjj.local api.bjj.local
```

Then open:

- Frontend: `https://app.bjj.local`
- API health: `https://api.bjj.local/actuator/health`

`minikube tunnel` is mainly required for `LoadBalancer` services. It does not
always make an ingress address on the Docker network reachable from macOS.

```bash
minikube tunnel
```

## 7. Redeploy Local Changes

> **Important:** `minikube image load <name> --overwrite` is **not reliable** for
> overwriting an existing tag. Docker Buildx emits an OCI *manifest list* with an
> attestation manifest by default, and Minikube's loader will not replace an
> existing single-arch image in the node's containerd store with that format. The
> load reports success, the tag keeps pointing at the **old** image, and the pod
> silently runs stale code after `rollout restart`. Use the procedure below.

Build a single-architecture image (no attestation/manifest list), force-evict the
stale image from the node's containerd store, then load the new one from a tar:

```bash
docker build \
  --provenance=false \
  --output type=docker \
  --file "$APP_REPO/src/bjjeire-api/Dockerfile" \
  --tag bjj-api:local \
  "$APP_REPO/src/bjjeire-api"

docker build \
  --provenance=false \
  --output type=docker \
  --file "$APP_REPO/src/bjjeire-app/Dockerfile" \
  --tag bjj-frontend:local \
  --build-arg VITE_APP_APP_URL=http://localhost:8080 \
  --build-arg VITE_APP_MSAL_CLIENT_ID= \
  --build-arg VITE_APP_MSAL_API_SCOPE= \
  "$APP_REPO"

# minikube image rm does not always evict from containerd — remove it directly:
minikube ssh -- "sudo crictl rmi docker.io/library/bjj-api:local" 2>/dev/null || true
minikube ssh -- "sudo crictl rmi docker.io/library/bjj-frontend:local" 2>/dev/null || true

docker save -o /tmp/bjj-api-local.tar bjj-api:local
docker save -o /tmp/bjj-frontend-local.tar bjj-frontend:local

minikube image load /tmp/bjj-api-local.tar
minikube image load /tmp/bjj-frontend-local.tar

kubectl rollout restart deployment/bjj-api --namespace bjj-platform-app
kubectl rollout status deployment/bjj-api --namespace bjj-platform-app

kubectl rollout restart deployment/bjj-frontend --namespace bjj-platform-app
kubectl rollout status deployment/bjj-frontend --namespace bjj-platform-app
```

Verify the running pod picked up new code by behaviour, not by image id — with
`imagePullPolicy: Never` and an unchanged tag, the kubelet may still report the
old `imageID` even when the new content is running. Check a log line or response
you changed instead:

```bash
kubectl logs --namespace bjj-platform-app deployment/bjj-api --tail=200
```

Use the same process with `bjj-frontend:local` and
`deployment/bjj-frontend` for frontend changes.

### Cleaner alternative: build directly in the cluster

`minikube image build` builds straight into the node's container runtime, so
there is no separate load step and no manifest-list pitfall. It does not use the
local Docker layer cache, so each build is a full rebuild:

```bash
minikube image build -t bjj-api:local -f "$APP_REPO/src/bjjeire-api/Dockerfile" "$APP_REPO/src/bjjeire-api"
kubectl rollout restart deployment/bjj-api --namespace bjj-platform-app

minikube image build -t bjj-frontend:local -f "$APP_REPO/src/bjjeire-app/Dockerfile" "$APP_REPO"
kubectl rollout restart deployment/bjj-frontend --namespace bjj-platform-app
```

After changing chart templates or values, rerun:

```bash
helm upgrade --install bjj-platform . \
  --namespace bjj-platform-app \
  -f values.yaml \
  -f values-local.yaml \
  --wait \
  --timeout 10m
```

## 8. Seed Local Data

Local values enable the `bjj-seeder:local` Helm hook. It runs after each
install or upgrade and upserts the JSON data bundled with the seeder image.

After changing seed data, rebuild and reload the image using the **reliable
reload procedure from section 7** (the `--provenance=false` build plus
`crictl rmi` and tar load). The plain `minikube image load` shown previously has
the same manifest-list pitfall described there.

```bash
docker build \
  --provenance=false \
  --output type=docker \
  --file "$APP_REPO/src/bjjeire-api/seeder.Dockerfile" \
  --tag bjj-seeder:local \
  "$APP_REPO"

minikube ssh -- "sudo crictl rmi docker.io/library/bjj-seeder:local" 2>/dev/null || true
docker save -o /tmp/bjj-seeder-local.tar bjj-seeder:local
minikube image load /tmp/bjj-seeder-local.tar
```

Run the seeder again:

```bash
helm upgrade bjj-platform . \
  --namespace bjj-platform-app \
  -f values.yaml \
  -f values-local.yaml \
  --wait \
  --timeout 10m
```

Monitor the hook while it runs:

```bash
kubectl get jobs,pods --namespace bjj-platform-app \
  --selector app.kubernetes.io/component=seeder

kubectl logs --namespace bjj-platform-app \
  --selector app.kubernetes.io/component=seeder \
  --all-containers
```

Successful jobs are deleted automatically by the Helm hook policy. The seeder
uses upserts, so rerunning it updates matching records instead of duplicating
them.

## 9. Troubleshooting

```bash
kubectl get pods --namespace bjj-platform-app
kubectl describe pod --namespace bjj-platform-app <pod-name>
kubectl logs --namespace bjj-platform-app deployment/bjj-api --tail=200
kubectl logs --namespace bjj-platform-app deployment/bjj-frontend --tail=200
kubectl logs --namespace ingress-nginx deployment/ingress-nginx-controller
kubectl get endpoints --namespace bjj-platform-app
kubectl top pods --namespace bjj-platform-app
helm status bjj-platform --namespace bjj-platform-app
helm history bjj-platform --namespace bjj-platform-app
helm get values bjj-platform --namespace bjj-platform-app
helm get manifest bjj-platform --namespace bjj-platform-app
```

Common failures:

- `ErrImageNeverPull`: build and load the missing `:local` image.
- `ImagePullBackOff` for MongoDB: confirm Docker and internet access.
- API template failure: confirm `bjj-mongodb-root-password` exists.
- Pending MongoDB pod: inspect the PVC and the `standard` storage class.
- Ingress returns 404: verify the ingress controller and `/etc/hosts`.
- Pod runs stale code after a redeploy: `minikube image load --overwrite` did not
  replace the tag (Buildx manifest-list issue). Confirm with
  `minikube ssh -- "sudo crictl images | grep bjj-"` and use the section 7 reload
  procedure.

## 10. Local Observability

Use the included observability profiles instead of copying the production
resource sizes into Minikube.

- `light` is recommended for normal development. It installs Prometheus,
  Alertmanager, Grafana, kube-state-metrics, the BJJ API dashboard, and local
  alert rules.
- `full` adds Loki, Tempo, and an OpenTelemetry Collector. The collector
  receives application OTLP telemetry and collects container logs from the
  Minikube node.

The light profile is suitable for a 6 GiB Minikube cluster. Allocate at least
8 GiB to Minikube before using the full profile; Docker Desktop must have more
memory assigned than Minikube requests.

Install the recommended light profile:

```bash
./observability/install.sh light
```

Install the full metrics, logs, and traces profile:

```bash
./observability/install.sh full
```

The installer refuses to run unless the active Kubernetes context is
`minikube`. Chart versions are pinned in `observability/install.sh` so local
upgrades are deliberate and reproducible. Observability-only app upgrades skip
the seeder hook because telemetry configuration does not require reseeding.

Access Grafana:

```bash
kubectl port-forward \
  --namespace observability \
  service/monitoring-grafana \
  3000:80
```

Open `http://localhost:3000` and sign in with `admin` / `admin`. The local
password is intentionally development-only.

Access Prometheus and Alertmanager in separate terminals:

```bash
kubectl port-forward \
  --namespace observability \
  service/monitoring-kube-prometheus-prometheus \
  9090:9090

kubectl port-forward \
  --namespace observability \
  service/monitoring-kube-prometheus-alertmanager \
  9093:9093
```

Verify discovery, rules, and telemetry:

```bash
./observability/install.sh status

kubectl get servicemonitor,prometheusrule --all-namespaces
kubectl logs --namespace observability daemonset/otel-collector --tail=100
kubectl top pods --namespace observability
```

### Trace acceptance-test runs (full profile)

The `bjj-platform-tests` suite ships an opt-in OpenTelemetry reporter that exports
one trace per run — a span per test with status, retries, and project — to the
same collector the API uses, so test traces and API traces land side by side
in Tempo. It activates only when `OTEL_EXPORTER_OTLP_ENDPOINT` is set; unset,
the reporter is never loaded.

From the `bjj-platform-tests` repository, with the `full` profile installed:

```bash
npm run otel:forward     # port-forwards otel-collector 4318 — keep running

APP_ENV=local \
BASE_URL=http://127.0.0.1:8080 \
API_URL=http://127.0.0.1:8080 \
OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 \
npm run test:smoke
```

Open Grafana (`npm run otel:grafana`, or the port-forward shown above) and go
to Explore → Tempo. Search for `service.name = bjj-platform-acceptance-tests`; a
failing test's time window can be correlated directly with API spans. Shards
of a single CI run share a `test.run.id` resource attribute.

The full profile also installs the **BJJ Platform Acceptance Tests** dashboard
(Dashboards → search "Acceptance"): pass/fail/flaky counts over time, failures
and p95 duration per project, suite run duration, and a table of recent failed
test spans linking to their traces. It is driven by TraceQL metrics, enabled
via Tempo's `local-blocks` metrics-generator processor in `values/tempo.yaml`
(`filter_server_spans: false` is required — test spans are INTERNAL kind).
Trend history is bounded by Tempo's local retention (24h).

Switching back to light mode removes Loki, Tempo, and the collector and clears
the API OTLP endpoint:

```bash
./observability/install.sh light
```

Remove the local observability namespace and restore the application to its
normal local values:

```bash
./observability/install.sh cleanup
```

For local Flux reconciliation tests, keep these values in a dedicated local
GitOps overlay and reference the same pinned chart versions. Do not modify the
production base with Minikube resource limits, local Grafana credentials, or
ephemeral storage settings.

## 11. Cleanup

Remove only the Helm release:

```bash
helm uninstall bjj-platform --namespace bjj-platform-app
```

Remove the namespace and its persistent MongoDB data:

```bash
kubectl delete namespace bjj-platform-app
```

Stop the cluster while preserving its state:

```bash
minikube stop
```

Delete the cluster completely:

```bash
minikube delete
```

## 12. Stripe test mode

Sign-up and shop payments use Stripe hosted Checkout. Locally, use a Stripe
**sandbox** (or test mode) key, never a live one. The API confirms a payment only
from the signed webhook (ADR-0013 in the app repo), so events must reach the
cluster. `local/stripe-cli.yaml` runs the Stripe CLI inside the namespace and
forwards events to both webhooks, so nothing has to stay open on the Mac.

1. Get the webhook signing secret the CLI uses for your key. It is the same on
   every run for the same key, so you only do this once:

   ```bash
   read -rs STRIPE_SECRET_KEY   # paste sk_test_… (or a restricted rk_test_… key); not echoed
   export STRIPE_SECRET_KEY
   docker run --rm -e STRIPE_API_KEY="$STRIPE_SECRET_KEY" \
     stripe/stripe-cli:v1.56.1 listen --print-secret
   ```

2. Store both in a Secret. The chart reads it through `secretEnv` in
   `values-local.yaml` (`optional`, so the API also starts without it):

   ```bash
   read -rs STRIPE_WEBHOOK_SECRET   # paste the whsec_… from step 1
   kubectl create secret generic bjj-api-stripe --namespace bjj-platform-app \
     --from-literal=secret-key="$STRIPE_SECRET_KEY" \
     --from-literal=webhook-secret="$STRIPE_WEBHOOK_SECRET" \
     --dry-run=client -o yaml | kubectl apply -f -
   unset STRIPE_SECRET_KEY STRIPE_WEBHOOK_SECRET
   ```

3. Restart the API so it reads the Secret, and start the forwarder:

   ```bash
   kubectl rollout restart deployment/bjj-api --namespace bjj-platform-app
   kubectl apply --namespace bjj-platform-app -f local/stripe-cli.yaml
   kubectl logs --namespace bjj-platform-app deploy/stripe-cli -c registration -f
   ```

   `Ready! … Your webhook signing secret is whsec_…` means it is forwarding.
   Each delivery is logged with the API's status: `[200]` is good, `[400]` means
   the Secret's `webhook-secret` does not match, `[503]` means the API still has
   the placeholder.

4. Pay on the port-forwarded site (`http://localhost:8080`) with test card
   `4242 4242 4242 4242`, any future date and any CVC. Checkout returns to
   `STRIPE_SUCCESS_URL_BASE` (`http://localhost:8080`). More test cards and
   resending a missed event: `docs/stripe-local.md` in the app repo.

Stop forwarding with
`kubectl delete --namespace bjj-platform-app -f local/stripe-cli.yaml`. A payment
made while nothing forwards stays awaiting payment until the event is resent.
