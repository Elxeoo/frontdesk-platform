# Alerting

kube-prometheus-stack ships 135 alert rules on this cluster (counted on 29 November 2026). If all of
them reached the phone, the important ones would drown in noise; if none did, a crashing pod would go
unnoticed. This page decides which alerts page a person and which stay in the Prometheus and
Alertmanager UIs.

The alerts in the Page table go to Telegram, matched by name
([`alertmanager-routing.yaml`](../platform/monitoring/config/alertmanager-routing.yaml)); the bot token
lives in a Secret created with `make telegram-secret`. Everything else stays in the Prometheus and
Alertmanager UIs.

On 29 November a test alert sent with `amtool` at 08:55:48 UTC reached the phone at 08:56. The routing
was checked in the configuration the operator generates: the `telegram` receiver is there, with no
`namespace` matcher added.

## Page

| Alert | Source | Fires when | Why it pages |
| --- | --- | --- | --- |
| `KubePodCrashLooping` | Chart, group `kubernetes-apps` | A container has been in `CrashLoopBackOff` for 15 minutes | A pod that keeps crashing serves nothing, and another restart will not fix it |
| `KubeJobFailed` | Chart, group `kubernetes-apps` | A Job has been `Failed` for 15 minutes | A failed `migrate` Job stops the release; a failed `night-audit` Job leaves the business day open |
| `NightAuditNotSucceeded` | [`night-audit-rule.yaml`](../platform/monitoring/config/night-audit-rule.yaml) | No successful night audit for 26 hours, for 15 minutes | The business day was not closed. Also catches a run that never starts, which `KubeJobFailed` cannot see |
| `ApiErrorBudgetBurn` | [`slo-rules.yaml`](../platform/monitoring/config/slo-rules.yaml) | More than 7.2% of api requests answered `5xx` over both the last hour and the last 5 minutes | Burn rate 14.4: 2% of the 30-day error budget is gone and the errors are still happening ([SLO](slo.md#page-alert-fast-burn)) |
| `FrontDeskEdgeProbeFailing` | [`edge-probe.yaml`](../platform/monitoring/config/edge-probe.yaml) | `GET /api/rooms` through Traefik, every 15 seconds, has not returned `200` with a room list for 1 minute | Guests cannot reach the api, and `ApiErrorBudgetBurn` may stay quiet ([below](#edge-probe)) |
| `RolloutAborted` | [`rollout-rule.yaml`](../platform/monitoring/config/rollout-rule.yaml) | Argo Rollouts reports a Rollout in phase `Abort` (metric `rollout_info`) | Nothing is down, but Git still describes a version the canary analysis rejected; the fix is a revert ([runbook](runbooks/rollout-abort.md)) |

The night audit runs daily at 02:00 Europe/Istanbul. 26 hours is one day plus two hours for a late
run and its retries. The rule reads `kube_cronjob_status_last_successful_time` from kube-state-metrics
and falls back to the CronJob's creation time when it has never succeeded.

## Edge probe

`ApiErrorBudgetBurn` counts requests the api answered. When the database is down, every api pod
fails `/readyz` within seconds, Kubernetes takes it out of the Service, and Traefik answers `503`
by itself: from then on the api records nothing, and the burn rate has nothing to burn. The same
happens if Traefik itself is down.

The Blackbox exporter ([`blackbox-exporter.yaml`](../platform/argocd/apps/blackbox-exporter.yaml),
values in [`blackbox-values.yaml`](../platform/monitoring/blackbox-values.yaml)) asks for
`http://traefik.traefik.svc.cluster.local/api/rooms` with `Host: frontdesk.localhost` every
15 seconds, the way a browser would. The check passes only on `200` with `"items"` in the body, so a page
from the web container does not count as the api answering. Prometheus stores the result as
`probe_success{job="frontdesk-edge"}`; `FrontDeskEdgeProbeFailing` fires after 1 minute of `0`: longer than a
database failover (about 20 s), so a failover does not page. It was 3 minutes until the failover game
day, where an outage of 170 s paged nobody.

Lab check, 2 December 2026: with the api scaled to 0, the alert was `pending` after 20 s and `firing`
within 81 s. `RolloutAborted` fired within 46 s of a canary abort and resolved after the revert.

No NetworkPolicy is needed today: the `monitoring` and `traefik` namespaces have none, and the
`frontdesk` policies already let Traefik reach the api. If `monitoring` gets a default deny, the
Blackbox pod needs egress to the Traefik pods on port 8000.

### Drill, 29 November 2026

Lab, synthetic traffic: k6 at 5 iterations per second through Traefik the whole time. The database
was stopped with CloudNativePG fencing (`kubectl cnpg fencing on frontdesk-db '*' -n frontdesk`):
PostgreSQL stops in both instances, the pods and volumes stay, and Argo CD does not undo it because
the Cluster manifest in Git does not set that annotation. `fencing off` started it again.

| Time (UTC) | Event |
| --- | --- |
| 08:18:01 | Last successful probe |
| 08:18:08 | Database fenced; `curl http://frontdesk.localhost/api/rooms` already returns `503` |
| 08:18:26 | No api pod Ready |
| 08:19:01 | Probe fails: `probe_success` 0, `probe_http_status_code` 503 |
| 08:19:30 | `FrontDeskEdgeProbeFailing` pending |
| 08:22:30 | `FrontDeskEdgeProbeFailing` **firing** |
| 08:23:01 | Database unfenced |
| 08:23:17 | api pod Ready, `curl` returns `200` |
| 08:24:01 | Probe succeeds again |
| 08:24:18 | Alert resolved |

**`ApiErrorBudgetBurn` stayed silent:** Prometheus has no `ALERTS` sample for it in the drill. The
api answered about ten `503`s in the first seconds, before its readiness probe failed; after that it
saw no requests at all, while Traefik kept answering k6 with `503`. The 1-hour error ratio stayed at
0.0001. The 5-minute ratio jumped to 0.085 and then 1.0 as the last few requests it had counted were
mostly errors, which only shows that the ratio means little once traffic stops reaching the api.

Not shown: this drill ran before the Telegram receiver existed, so the page did not reach a phone.

## Not paged

| Alerts | Decision | Reason |
| --- | --- | --- |
| `KubeControllerManagerDown`, `KubeSchedulerDown`, `KubeProxyDown`, `etcd*` | Turned off in [`values.yaml`](../platform/monitoring/values.yaml) | k3s binds these components' metrics to 127.0.0.1 and a single server keeps state in SQLite, so the targets would always be down |
| `Watchdog` | Not to the phone; to the outside heartbeat every minute | It always fires to prove the alert pipeline works; its silence is the signal |
| `InfoInhibitor` | Never notifies | It exists only to hold back `info` alerts while nothing more severe fires |
| `NodeMemoryMajorPagesFaults`, `NodeDiskIOSaturation` and the other node-exporter alerts | UI only | The three k3d nodes are containers on one WSL kernel, so node metrics describe the laptop, not the service. Both were pending on 29 November |
| `CPUThrottlingHigh` | UI only | Small CPU limits throttle some pods, Grafana among them at start-up; no guest notices |
| Every other chart alert | UI only | Useful when investigating; nothing a person must act on at night in this lab |

## Watchdog does not prove delivery

`Watchdog` fires all the time. Sent to an outside heartbeat service, its regular pings prove that
Prometheus evaluates rules and that Alertmanager is running and can reach the internet. They do not
prove that a page reaches the phone: the heartbeat and Telegram are different receivers. If the bot
token is revoked, the bot is blocked or Telegram rejects the message, Alertmanager keeps pinging the
heartbeat, the heartbeat stays green, and every page is lost without a sound.

Alertmanager counts each notification it could not deliver in
`alertmanager_notifications_failed_total`, labelled by `integration` (`telegram`, `webhook`, ...) and
`reason` (`authError`, `clientError`, ...). The series already exist with value `0`. The chart also
ships `AlertmanagerFailedToSendAlerts` (more than 1% of one integration's notifications failed over
15 minutes, for 5 minutes, severity `warning`).

The catch: an alert that says "Telegram is broken" cannot travel over Telegram. It is reported
through the other path instead, by silencing the heartbeat
([`alertmanager-routing.yaml`](../platform/monitoring/config/alertmanager-routing.yaml)):

```yaml
# While Telegram deliveries fail, Watchdog is held back, the outside heartbeat stops,
# and the heartbeat service raises the alarm over its own channel.
inhibitRules:
  - sourceMatch:
      - name: alertname
        value: AlertmanagerFailedToSendAlerts
      - name: integration
        value: telegram
    targetMatch:
      - name: alertname
        value: Watchdog
```

For a pager that sends a few messages a day, a ratio over 15 minutes is enough: a single failed
message out of a handful is far above 1%.

## Heartbeat

`Watchdog` is routed to a healthchecks.io check every minute (`groupInterval` and `repeatInterval`
of 1 minute); the ping URL is in the `alertmanager-heartbeat` Secret (`make heartbeat-secret`),
because anyone holding it could report a healthy cluster. The check expects a ping every 5 minutes
with 5 minutes of grace, so it reports the cluster down about 10 minutes after the last ping, over
Telegram and e-mail. On 29 November the check turned green within minutes of the Secret being
created.

Stopping the cluster on purpose also stops the pings, so the check is paused on healthchecks.io
before `k3d cluster stop`; the first ping after the restart resumes it.

Not tested yet: the inhibit rule. Proving it means breaking Telegram delivery, for example by
revoking the bot token, and watching the heartbeat go silent.

## Check

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090
```

http://localhost:9090/alerts lists `NightAuditNotSucceeded` in the group `night-audit`. On
29 November 2026 it was loaded with health `ok` and state `inactive`.
