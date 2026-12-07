# Runbooks

> **Names before an environment moves.** These runbooks use the platform's new
> names: namespace `bjj-platform-app`, Flux objects and Helm release `bjj-platform`,
> and gitops paths under `bjj-platform`. Each cluster gets them when it moves
> (bjj-platform spec 009, slice 6: dev, then staging, then production). Until
> then, a cluster still runs the live names before the move: namespace `bjjeire-app`, release `bjj-eire`, gitops paths `kubernetes/apps/base/bjj-eire*`.

| Runbook | When |
|---|---|
| [release-a-chart.md](release-a-chart.md) | Shipping a chart change to an environment |
| [mongodb-statefulset-recovery.md](mongodb-statefulset-recovery.md) | A MongoDB upgrade is stuck in a rollback loop |
| [sync-ephemeral-values.md](sync-ephemeral-values.md) | Changing preview-environment values |
| [local-install.md](local-install.md) | Running the stack on minikube or kind |

Architecture reference is in [../architecture.md](../architecture.md); the
reasoning behind the charts' more surprising choices is in [../adr/](../adr/).
