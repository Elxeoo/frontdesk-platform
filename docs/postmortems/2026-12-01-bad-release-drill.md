# Postmortem: bad api release stopped by the canary analysis

> **Lab drill, synthetic traffic.** A planned exercise on the local k3d cluster on 1 December 2026.
> The bad release was shipped on purpose; no real guest or reservation was involved.

| | |
| --- | --- |
| Date | 1 December 2026, 07:59 to 08:01 UTC (release), until 08:14 UTC (follow-up) |
| Impact | 4,007 failed requests (3.7% of all api requests while the canary ran); no failed requests after the abort |
| Detection | Canary analysis, first measurement, 90 seconds after the canary pod was ready |
| Recovery | Automatic: the Rollout aborted itself 91 seconds after the canary pod was ready |
| Error budget | About 0.04% of the 30-day budget |

![The canary analysis fails and the Rollout aborts](../demo/canary-abort.gif)

## Summary

A release of the api with a fault switch turned on (`FAULT_ERROR_RATE=0.25`: a quarter of requests
answer `500`) was merged through the normal pull request path ([#136](https://github.com/Elxeoo/frontdesk-platform/pull/136)). Argo
Rollouts started one canary pod next to the four stable pods. The background analysis measured the
canary's error ratio at 0.251, above the 0.072 failure threshold, and the Rollout aborted: the canary
pod was removed and the stable version served every request. Nobody acted until the abort was complete.

The follow-up did not go as smoothly. The revert of the switch
([#137](https://github.com/Elxeoo/frontdesk-platform/pull/137)) was not applied for more than ten
minutes, because Argo CD kept retrying the sync of the aborted revision.

## Setup

- k6 with 5 virtual users (`load/checkin-wave.js`), about 810 requests per second to the api; the HPA
  held the api at 5 pods.
- A `curl` loop through Traefik, one `GET /api/rooms` every 0.2 seconds, logging the status and the
  `X-Served-By` pod: what a reception screen would have seen.
- A logger of the Rollout's phase, its pods by `rollouts-pod-template-hash`, and the AnalysisRun phase,
  every 2 seconds.

## Timeline (UTC)

| Time | Event |
| --- | --- |
| 07:58:51 | 5 stable api pods (`6b9bf87768`) ready under load |
| 07:59:15 | #136 merged; Argo CD refreshed by hand to skip its polling interval |
| 07:59:35 | Argo CD applied the new pod template; the Rollout started step 0 (`setWeight: 20`) |
| 07:59:38 | Canary pod (`5548b58975`) ready: 1 canary and 4 stable pods; AnalysisRun `api-5548b58975-8` running |
| 07:59:39 | First `500` seen by the `curl` loop, from the canary pod |
| 08:01:07 | First measurement: `error-ratio` 0.251 (Failed), `p95-latency` 0.017 s |
| 08:01:09 | Rollout `Degraded`, `RolloutAborted` |
| 08:01:14 | Canary pod gone; 5 stable pods |
| 08:01:45 | Revert PR #137 opened |
| 08:03:52 | #137 merged |
| 08:14:12 | Argo CD still in the sync of #136: retry 4 of 5, `waiting for deletion of hook batch/Job/migrate` |
| 08:14:22 | Sync operation terminated by hand |
| 08:17 | Argo CD could not fetch the repository (`lookup github.com ... server misbehaving`): the laptop's VPN had changed servers and the WSL virtual machine lost its route to the internet. The revert was not applied before the drill ended |

## Measurements

From Prometheus (`http_server_request_duration_seconds_count`, increase from 07:59:20 to 08:01:30)
and from the logs above.

| Measure | Value |
| --- | --- |
| Merge to canary pod ready | 23 s (Argo CD refresh by hand) |
| Canary ready to abort | 91 s, of which 90 s are the analysis's `initialDelay` |
| Requests to the canary pod | 15,978, of which 4,007 failed (25.1%) |
| Requests to all api pods | 108,744, of which 4,007 failed (3.7%) |
| `curl` loop (one reception screen) | 26 failed of 504 (5.2%), all between 07:59:39 and 08:01:07 |
| Failed requests after the abort | 0 |
| Error budget spent | 4,007 / (810 requests/s × 30 days × 0.005) ≈ 0.04%, about 5 seconds of full outage at this traffic |

The budget is computed against the drill's own traffic held for 30 days, because the lab cluster has no
steady 30-day traffic to measure against ([error budget](../slo.md#error-budget)).

## Root cause

The release carried a configuration that made a quarter of requests fail. It passed CI, because the
fault switch is not active in the tests, and it would also pass any check that runs before deploy: the
failure appears only when the new version serves real requests. That is the case the canary analysis
exists for.

The slow follow-up has a separate cause. Argo CD's automated sync of the bad revision waits for every
resource in a sync wave to become healthy. An aborted Rollout is `Degraded` and stays so, so the sync
fails and is retried (`retry.limit: 5`, backoff up to 3 minutes, each attempt re-running the migration
hook). A newer commit is applied only after the running operation ends. The same delay was seen in the
first check of the analysis on 29 November (about 11 minutes, [canary releases](../canary.md)).

## What went well

- The abort needed no person: from the first failed request to the last one took 87 seconds.
- Analysing only the canary pods was what caught it: over all pods the error ratio was 3.7%, below the
  7.2% failure threshold; over the canary pod it was 25%.
- Latency stayed inside the SLO (p95 0.017 s), so the failure was visible only in the error ratio, as
  expected for this fault.

## What went badly

- The revert did not reach the cluster for more than ten minutes. During that time Git described a
  version that the cluster had rejected, and Argo CD reported the application as `Degraded`.
- The drill depended on the laptop's network: the VPN changing servers cut the cluster off from GitHub
  and from the heartbeat, which also ended the measurement of the revert.

## Actions

| Action | Status |
| --- | --- |
| [Rollout abort runbook](../runbooks/rollout-abort.md), including terminating the stuck sync | Done |
| Measure the revert path again with the runbook's terminate step, on a network that reaches GitHub | Done, 2 December: with the stuck sync terminated and GitHub reachable again, a refresh applied the revert in 26 s and the Rollout became Healthy without a new canary |
| Decide whether the `frontdesk` Application needs five sync retries: fewer retries shorten the wait after an abort, but also give up sooner on short outages of the database or the registry | Open |
| Send a Telegram notification when a Rollout aborts; today only the Rollout status shows it | Done, 2 December: `RolloutAborted` ([alerting](../alerting.md)) |
