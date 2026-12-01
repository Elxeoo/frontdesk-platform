# Rollout abort runbook

What to do after the canary analysis has aborted an api release. The steps were followed in the
[bad-release drill of 1 December 2026](../postmortems/2026-12-01-bad-release-drill.md) on the local k3d
cluster; outputs are shortened.

## What the abort already did

Nothing in this runbook is needed to protect users: by the time the Rollout reports `RolloutAborted`, the
canary pods are scaled down and only the stable version serves. The work left is to find out why the new
version failed and to make Git describe the stable version again.

## Symptoms

- Rollout `Degraded`, message `RolloutAborted: ... Metric "error-ratio" assessed Failed` (or
  `p95-latency`).
- The latest AnalysisRun is `Failed`.
- Argo CD shows the `frontdesk` Application `Degraded`, and its sync of the bad revision keeps
  retrying (`waiting for deletion of hook batch/Job/migrate` or `waiting for healthy state of
  argoproj.io/Rollout/api`).

```sh
kubectl argo rollouts get rollout api -n frontdesk
kubectl get analysisrun -n frontdesk --sort-by=.metadata.creationTimestamp
kubectl get application frontdesk -n argocd \
  -o jsonpath='{.status.health.status} {.status.operationState.phase} retry={.status.operationState.retryCount}{"\n"}'
```

## Steps

1. **Confirm the stable version serves.** Every api pod belongs to the stable ReplicaSet and is ready:

   ```sh
   kubectl get rollout api -n frontdesk -o jsonpath='{.status.stableRS}{"\n"}'
   kubectl get pods -n frontdesk -l app.kubernetes.io/name=api -L rollouts-pod-template-hash
   ```

   If the pods are not ready, this is no longer a release problem: use the
   [Kubernetes triage runbook](k8s-triage.md).

2. **Read why the analysis failed.** The failed measurement holds the value that crossed the threshold
   ([thresholds](../canary.md#analysis)):

   ```sh
   kubectl get analysisrun <name> -n frontdesk \
     -o jsonpath='{range .status.metricResults[*]}{.name}{" "}{.phase}{" "}{.measurements[-1].value}{"\n"}{end}'
   ```

   Then look at the canary's own errors. Its pods are gone, but its hash is in the AnalysisRun name
   (`api-<hash>-<n>`) and in Prometheus:

   ```promql
   sum by (http_response_status_code) (increase(http_server_request_duration_seconds_count{job="frontdesk/api", rollouts_pod_template_hash="<hash>"}[10m]))
   ```

3. **Make Git describe the stable version.** Revert the change that started the release in a pull
   request (`git revert <commit>`), or, for a bot promotion, revert the bot PR's commit. The Rollout stays
   aborted until the pod template in Git matches the stable pods again or a new version arrives.

4. **Stop the retries of the failed sync.** Argo CD applies the revert only after it has given up on the
   bad revision: its sync keeps waiting for a Rollout that will not become healthy, and retries up to five
   times. In the drills on 29 November and 1 December this held the revert back for more than ten
   minutes. Terminate the running operation; the next automated sync uses the newest commit:

   ```sh
   kubectl patch application frontdesk -n argocd --type merge \
     -p '{"status":{"operationState":{"phase":"Terminating"}}}'
   kubectl annotate application frontdesk -n argocd argocd.argoproj.io/refresh=normal --overwrite
   ```

5. **Verify.** The Application is `Synced` and `Healthy` at the revert commit, and the Rollout is
   `Healthy` with the same stable ReplicaSet. A revert that restores the stable pod template does not
   start a new canary.

   ```sh
   kubectl get application frontdesk -n argocd -o jsonpath='{.status.sync.revision} {.status.sync.status} {.status.health.status}{"\n"}'
   kubectl argo rollouts get rollout api -n frontdesk
   ```

## If the analysis was wrong

When the new version is fine and the measurement was not (for example a burst of errors caused by
something else), fix that cause first, then run the canary again without a new commit:

```sh
kubectl argo rollouts retry rollout api -n frontdesk
```

Do not `promote` an aborted release to skip the analysis: that sends every request to a version the
analysis has just rejected.
