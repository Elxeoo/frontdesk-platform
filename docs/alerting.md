# Alerting

kube-prometheus-stack ships 135 alert rules on this cluster (counted on 29 November 2026). If all of
them reached the phone, the important ones would drown in noise; if none did, a crashing pod would go
unnoticed. This page decides which alerts page a person and which stay in the Prometheus and
Alertmanager UIs.

Delivery to the phone (Telegram) is not configured yet. Today every alert is visible only in
Alertmanager; routing will match the alert names below.

## Page

| Alert | Source | Fires when | Why it pages |
| --- | --- | --- | --- |
| `KubePodCrashLooping` | Chart, group `kubernetes-apps` | A container has been in `CrashLoopBackOff` for 15 minutes | A pod that keeps crashing serves nothing, and another restart will not fix it |
| `KubeJobFailed` | Chart, group `kubernetes-apps` | A Job has been `Failed` for 15 minutes | A failed `migrate` Job stops the release; a failed `night-audit` Job leaves the business day open |
| `NightAuditNotSucceeded` | [`night-audit-rule.yaml`](../platform/monitoring/config/night-audit-rule.yaml) | No successful night audit for 26 hours, for 15 minutes | The business day was not closed. Also catches a run that never starts, which `KubeJobFailed` cannot see |
| `ApiErrorBudgetBurn` | [`slo-rules.yaml`](../platform/monitoring/config/slo-rules.yaml) | More than 7.2% of api requests answered `5xx` over both the last hour and the last 5 minutes | Burn rate 14.4: 2% of the 30-day error budget is gone and the errors are still happening ([SLO](slo.md#page-alert-fast-burn)) |

The night audit runs daily at 02:00 Europe/Istanbul. 26 hours is one day plus two hours for a late
run and its retries. The rule reads `kube_cronjob_status_last_successful_time` from kube-state-metrics
and falls back to the CronJob's creation time when it has never succeeded.

## Not paged

| Alerts | Decision | Reason |
| --- | --- | --- |
| `KubeControllerManagerDown`, `KubeSchedulerDown`, `KubeProxyDown`, `etcd*` | Turned off in [`values.yaml`](../platform/monitoring/values.yaml) | k3s binds these components' metrics to 127.0.0.1 and a single server keeps state in SQLite, so the targets would always be down |
| `Watchdog` | Not to the phone; planned for an external heartbeat | It always fires to prove the alert pipeline works; its silence is the signal |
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

The catch: an alert that says "Telegram is broken" cannot travel over Telegram. The proposal is to
report it through the other path, by silencing the heartbeat:

```yaml
# Proposed, not applied: spec.inhibitRules of an AlertmanagerConfig.
# While Telegram deliveries fail, Watchdog is held back, the outside heartbeat stops,
# and the heartbeat service raises the alarm over its own channel (e-mail).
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

**Not built, because there is nothing to watch yet.** No Telegram receiver and no heartbeat exist,
so the counter for `telegram` cannot rise and there is no second channel to report on. Building
the rule now would add a check that cannot be tested. It belongs with the Telegram receiver and the
heartbeat; the drill then is to revoke the bot token and see the heartbeat go silent.

## Check

```bash
kubectl port-forward -n monitoring svc/kube-prometheus-stack-prometheus 9090:9090
```

http://localhost:9090/alerts lists `NightAuditNotSucceeded` in the group `night-audit`. On
29 November 2026 it was loaded with health `ok` and state `inactive`.
