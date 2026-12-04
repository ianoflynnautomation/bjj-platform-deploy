# ADR-0008: MongoDB runs as a single-node replica set

- **Status:** Accepted
- **Date:** 2026-11-17
- **Applies to:** `bjj-eire-mongodb/artifact/templates/configmap-scripts.yaml`, `deployment.yaml`, `values.yaml` (`mongodb.replicaSet`); every MongoDB URI in `bjj-eire-api` and the seeder Job; the exporter in `bjjeire-gitops`

## Context

The API (`bjjeire-java` ADR-0017) runs work that must follow a write, such as
copying a competitor's new name to their sign-ups, from Spring Modulith's event
publication registry. The registry writes in MongoDB transactions. MongoDB
refuses transactions on a standalone server:
`Transaction numbers are only allowed on a replica set member or mongos`.

The chart ran a standalone `mongod`, one pod, non-root (uid 999), with
authentication.

## Decision

`bjj-mongodb` runs `mongod` as the only member of replica set `rs0`
(`mongodb.replicaSet.enabled: true` by default):

- The container starts through `replica-set-entrypoint.sh`. It writes a fresh
  random keyfile (required with authentication) to an in-memory `emptyDir` on
  each start; one member only talks to itself, so the key need not persist.
- The startup and readiness probes run `replica-set-ready.sh`. It initiates the
  set on the first check and passes only when the node is the writable primary.
  Probe timings still come from values.
- The member is named `localhost:27017`. The pod is not behind a headless
  Service, and a pod IP changes on restart, so no other name is stable.
  **Every client connects with `directConnection=true`**: the API and seeder
  URIs in this repo, the in-pod exporter, and the exporter in `bjjeire-gitops`.
- `replicaCount` above 1 with `replicaSet.enabled` fails the render.

## Consequences

- The API can use transactions; the version that needs them must not be promoted
  to a cluster before this chart.
- **Upgrading an existing standalone keeps its data.** The pod restarts as an
  uninitiated member, the first probe initiates the set, and the node is primary
  in a few seconds. Writes fail during that window.
- A client that connects **without** `directConnection=true` discovers the
  member `localhost:27017` and cannot reach it. The symptom is a server
  selection timeout, not an authentication error.
- Probes now authenticate (the ping did not). They read the root credentials
  from the container's environment, as `mongod` already does.
- Scaling to a real three-member set needs a headless Service, a persistent
  shared keyfile from Key Vault, and member names that survive restarts. This
  decision does not provide them.

## Alternatives considered

- **Bitnami or the MongoDB Community Operator.** Rejected: a large change of
  ownership for one node, and the existing StatefulSet's volume would need a
  migration ([ADR-0006](0006-mongodb-volumeclaimtemplate-labels.md)).
- **A keyfile from Key Vault through External Secrets.** Not needed for one
  member. It becomes required with a second member.
- **Member named after a headless Service.** Rejected for now: adding one changes
  `serviceName`, an immutable StatefulSet field.
