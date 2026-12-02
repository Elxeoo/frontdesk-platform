# Game day: database failover and restore

> **Lab drill, synthetic traffic.** A planned exercise on the local k3d cluster on 1 December 2026. The
> primary was stopped and a table was dropped on purpose.

| | |
| --- | --- |
| Date | 1 December 2026, 08:56 to 09:12 UTC |
| Questions | What does the reception screen see when the PostgreSQL primary is lost? How long does it take to get a dropped table back from a backup? |
| Main finding | Deleting the primary pod caused 170 s of failed requests, because the old primary waited the default 180 s smart shutdown before the replica could be promoted. Fixed in [#140](https://github.com/Elxeoo/frontdesk-platform/pull/140): now 8 s |
| Restore | Dropped table back in the live database 27 s after the `DROP TABLE` |

![The primary crashes and the replica takes over](../demo/db-failover-crash.gif)

## Setup

- CloudNativePG Cluster `frontdesk-db`: two instances, primary and streaming replica on different nodes.
- k6 with 5 virtual users (`load/checkin-wave.js`) as background load; the api served about 330
  requests per second. k6's own error counts are not used below: a failed request returns in under a
  millisecond and k6 then sends the next one at once, so a few seconds of outage turn into hundreds of
  thousands of failed requests.
- A `curl` loop through Traefik, one `GET /api/rooms` every 0.2 s with a 2 s timeout, logging the status:
  what one reception screen would see. `000` is a timeout.
- A logger of the Cluster phase, the current and target primary, the instance pods with their role, and
  the api pods' readiness, every second.
- The recordings show a terminal view of the same data, refreshed every second.

## Failover runs

| Run | How the primary was stopped | Delete to new primary | Failed requests at the reception screen |
| --- | --- | --- | --- |
| 1 | `kubectl delete pod frontdesk-db-2` (default `smartShutdownTimeout`, 180 s) | 183 s | 774 of 959, from 08:57:12 to 09:00:02 (170 s) |
| 2 | `kubectl delete pod frontdesk-db-1 --grace-period=0 --force` (a crash) | 21 s | 36 (6 timeouts, 30 `503`), from 09:03:40 to 09:03:58 (18 s) |
| 3 | `kubectl delete pod frontdesk-db-2` with `smartShutdownTimeout: 15` (patched live) | 19 s | 37 `503`, from 09:05:15 to 09:05:23 (8 s) |

### Run 1: the primary waits for its clients

| Time (UTC) | Event |
| --- | --- |
| 08:56:56 | `kubectl delete pod frontdesk-db-2`; PostgreSQL starts a smart shutdown |
| 08:56:57 | Operator: `Current primary isn't healthy, initiating a failover`; target primary `pending` |
| 08:57:09 | First api pod not ready |
| 08:57:12 | First `503` at the reception screen |
| 08:59:59 | Old primary stopped; `Failing over from frontdesk-db-2 to frontdesk-db-1` |
| 09:00:00 | frontdesk-db-1 is primary |
| 09:00:02 | Last `503` |
| 09:00:12 | Cluster healthy, 2 of 2 instances ready |

The operator decided to fail over one second after the delete, then waited for the old primary to stop
before it promoted the replica. A smart shutdown waits for every client to disconnect, and the api's
connection pool never does, so the wait ran to the full 180 s. The api could not reach a working primary
in that time and reported itself not ready; Traefik answered `503`.

Recording, sped up 4 times:

![Deleting the primary: three minutes of 503s](../demo/db-failover-graceful.gif)

### Run 2: a crash

With the pod removed at once there was nothing to wait for: the operator chose the replica at 09:03:39,
three seconds after the delete, and it was primary at 09:03:57. Until the api noticed, requests waited
on a connection that did not answer, which is why the first failures were timeouts rather than `503`.

### Run 3: shorter smart shutdown

With `smartShutdownTimeout: 15` the old primary stopped after 15 s, and the delete behaved like the crash.
The trade-off is that a client still in a transaction after 15 s is disconnected and its transaction
rolled back; the api's requests take milliseconds. The value went into Git in #140.

### Alerts

- `ApiErrorBudgetBurn` did not fire in any run. Requests that Traefik answers with `503` because no api
  pod is ready never reach the api, so the api's metrics do not count them.
- `FrontDeskEdgeProbeFailing` went `pending` at 08:58:30 in run 1 and cleared at 09:01:15, before its
  `for: 3m` was reached. A 170 s outage of check-in paged nobody.

## Restore drill

| Time (UTC) | Step |
| --- | --- |
| 09:09:49 | `pg_dump -Fc` of the `frontdesk` database from the primary, streamed to the laptop's disk outside the cluster: 10.6 MB in 2.5 s; `pg_restore --list` shows the data of all four tables |
| 09:11:19 | The accident: `DROP TABLE night_audit_reports` (seven closed business days); `GET /api/night-audit/reports/latest` answers `500` |
| 09:11:20 | New one-instance Cluster `frontdesk-restore` in a separate namespace, same image |
| 09:11:42 | Cluster ready (22 s) |
| 09:11:45 | `pg_restore` done (3 s): 7 audit reports and 420,616 reservations, the counts taken before the backup |
| 09:11:46 | `pg_dump -t night_audit_reports` from the restored Cluster into the live database (1 s); the endpoint answers `200`, seven reports back |

**RTO 27 s**, not counting the time to notice the problem. **RPO**: everything written after the last
`pg_dump`; backups are taken by hand, so nothing bounds it. The table held only closed days, so no data
written after 09:09:49 was lost here.

The replica could not have helped: it applied the `DROP TABLE` as soon as the primary did. Two copies
protect against a lost pod or node, not against lost data.

## What went well

- A crashed primary was replaced in about 20 s with no one acting, and the old instance rejoined as a
  replica.
- Restoring next to the live database, instead of over it, let the data be checked before anything was
  written back, and brought back only the lost table.

## What went badly

- The more common way of losing a primary (a pod deleted by a drain, an eviction or a person) caused
  the longest outage, because of a default nobody had looked at.
- The outage did not page: the burn-rate alert cannot see it and the edge probe needs 3 minutes.

## Actions

| Action | Status |
| --- | --- |
| `smartShutdownTimeout: 15` | Done, #140 |
| [Database failover and restore runbook](../runbooks/db-failover.md) with RTO and RPO | Done |
| Scheduled backups and WAL archiving to Blob Storage, so the RPO is bounded | Open |
| Decide whether the edge probe should page sooner than 3 minutes, now that a failover takes about 20 s | Done, 2 December: probe every 15 s, pages after 1 minute ([alerting](../alerting.md#edge-probe)) |
| Use `kubectl cnpg promote` before draining the primary's node, so planned maintenance does not wait for a shutdown | In the runbook |

## Side events the same morning

Restarting the WSL virtual machine (to recover its network, see the
[bad-release drill](2026-12-01-bad-release-drill.md)) brought the k3d containers back in a different order,
and the server node moved from 172.21.0.2 to 172.21.0.3. The database's NetworkPolicy to the API server
allowed only the old address, so the instances could not start and the api was down until the policy was
widened to the k3d network ([#139](https://github.com/Elxeoo/frontdesk-platform/pull/139)). CloudNativePG
failed over on its own during that time.
