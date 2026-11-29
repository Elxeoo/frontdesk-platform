# ADR-0009: The api runs as an Argo Rollout with replica-based canary steps

- **Status:** Accepted
- **Date:** 2026-11-29

## Context

A Deployment replaces every api pod as soon as a new digest is merged. Argo Rollouts can release the new
version to part of the pods first, wait, and stop there if something is wrong. There are two ways to hand
the api to Rollouts:

- **A Rollout instead of the Deployment.** The Rollout carries the pod template and the canary steps; the
  Deployment is deleted.
- **A Rollout with `workloadRef`.** The Deployment stays in Git as the source of the pod template; the
  Rollout points at it, and the Rollouts controller scales the Deployment to zero and runs the pods itself.

`workloadRef` makes the move gentle: the old pods keep serving until the Rollout's pods are ready, and
backing out means deleting the Rollout and scaling the Deployment up again. The cost is that two objects
describe one workload, and the one that holds the pod template (the Deployment) is the one that never
runs a pod. Every reader, `kubectl get deploy` and the Argo CD tree show an api Deployment at zero
replicas.

A direct Rollout is one object with the template and the steps together. Its cost is the switch itself: Argo CD creates the Rollout and prunes the
Deployment in the same sync, so the api can be without a ready pod for a few seconds.

## Decision

- **A direct Rollout** (`deploy/base/rollout.yaml`). The switch is meant to stay, and the few seconds of
  the switch happen once, in a lab. The HPA now targets `argoproj.io/v1alpha1` `Rollout` `api`; the
  Rollout has no `spec.replicas`, so the HPA keeps owning the count.
- **Canary steps:** 20% of pods, pause 3 minutes, 50%, pause 3 minutes, then 100%. The pauses give
  Prometheus time to scrape the canary pods (every 30 seconds).
- **No traffic router.** Traefik sends each request to any ready pod behind the `api` Service, stable or
  canary alike. The weight is therefore a share of **pods**, and requests follow it only roughly.
- Sync waves: the Rollout carries `argocd.argoproj.io/sync-wave: "2"`, after the migration hook. The HPA
  moves to wave 3: in wave 0 it pointed at a Rollout that did not exist yet, reported Degraded, and the
  first sync stopped there.

## Real weight per replica count

The controller picks the canary and stable pod counts closest to the requested weight, and may run one
pod more than the HPA asks for (the default `maxSurge` of 25%, rounded up). With a weight between 1% and
99% it never runs zero canary pods. From `approximateWeightedCanaryStableReplicaCounts` in
`utils/replicaset/canary.go`, v1.10.2:

| HPA replicas | Step 20%: canary + stable | Real share | Step 50%: canary + stable | Real share |
| --- | --- | --- | --- | --- |
| 1 (local minimum) | 1 + 1 | 50% | 1 + 1 | 50% |
| 2 (base minimum) | 1 + 2 | 33% | 1 + 1 | 50% |
| 3 | 1 + 3 | 25% | 2 + 2 | 50% |
| 4 | 1 + 4 | 20% | 2 + 2 | 50% |
| 5 (maximum) | 1 + 4 | 20% | 3 + 3 | 50% |

The lab runs matched the rows for 1 and 5 replicas (1 + 1; 1 + 4 and 3 + 3). On the idle local cluster the HPA runs one pod, so the 20% step is really 50%: one canary pod next to
one stable pod. The 20% step means 20% only from four replicas up.

## Consequences

- The switch cost what was expected: the `curl` loop through Traefik got `503` for 5 seconds while the
  Deployment was gone and the Rollout's first pod was not ready yet (lab, 29 November 2026,
  [canary releases](../canary.md#lab-runs-29-november-2026)).
- The api's pods are created by the Rollouts controller, not by the Deployment controller.
  `kubectl rollout` and `kubectl set image deployment/api` no longer apply to the api;
  `kubectl argo rollouts get rollout api -n frontdesk` shows the steps and both ReplicaSets.
- Every promotion now takes at least six minutes (two pauses) instead of one pod start.
- The share of requests that reaches the canary is approximate (see the table) and moves when the HPA
  changes the pod count during a step.
- Next step: a traffic router (Traefik weighted routing through Gateway API `HTTPRoute` weights, which
  Rollouts supports through a plugin) would make the weight a share of requests and allow 20% on one pod.

## Sources

- Rollout specification and `workloadRef`: https://argo-rollouts.readthedocs.io/en/stable/features/specification/
- Migrating a Deployment: https://argo-rollouts.readthedocs.io/en/stable/migrating/
- Canary without a traffic router: https://argo-rollouts.readthedocs.io/en/stable/features/canary/
- Weight to replica count: https://github.com/argoproj/argo-rollouts/blob/v1.10.2/utils/replicaset/canary.go
