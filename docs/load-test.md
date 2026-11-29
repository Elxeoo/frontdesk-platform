# Load test: the 14:00 check-in wave

> **Lab, synthetic traffic.** One run of a k6 script against a local k3d cluster on a laptop
> (3 nodes as containers on one WSL kernel). It shows that the api scales out under a wave and back in
> afterwards. It does not say how many guests a real hotel could serve.

## Scenario

[`load/checkin-wave.js`](../load/checkin-wave.js) imitates the front desk when the afternoon arrivals
come in: traffic builds up, peaks, falls, and stays quiet for a while.

| Stage | Duration | Iterations per second |
| --- | --- | --- |
| Warm-up | 2 min | 5 to 50 |
| Ramp to peak | 2 min | 50 to 250 |
| Peak | 4 min | 250 |
| Ramp down | 2 min | 250 to 5 |
| Quiet afternoon | 6 min | 5 |

The executor is `ramping-arrival-rate`: k6 starts iterations at the rate in the table whether or not
the api keeps up, so a slow api shows up as latency and errors instead of fewer requests.

Each iteration is one receptionist action. 90% are reads: arrivals (40%), rooms (20%), in-house
(15%), departures (10%) and one room (5%). 10% book a room, read the booking back and cancel it,
which is three requests. On average an iteration is 1.2 requests, so the peak is about 300 requests
per second.

**No double bookings.** Each iteration number owns one room-night: the room is the iteration number
modulo the number of rooms, the night is the iteration number divided by it. Two bookings in a run
never overlap, so the api never answers `409` for R2. The room order is shuffled and the first night is
a random year ahead, and every booking is cancelled at the end of its iteration, so runs do not collide
with each other or with the demo data.

**Host header.** k6 resolves names through DNS, and the DNS server here does not map
`frontdesk.localhost` to this machine (`curl` treats `.localhost` specially, k6 does not). The script
sends requests to `http://127.0.0.1`, the k3d load balancer, with `Host: frontdesk.localhost`, so
Traefik picks the same route a browser gets.

```bash
k6 run load/checkin-wave.js
k6 run -e PEAK_RATE=300 load/checkin-wave.js     # a higher peak
```

## Autoscaling setup

[`deploy/base/hpa.yaml`](../deploy/base/hpa.yaml): CPU utilization target 70% of the 200m request,
that is 140m per pod; 1 to 5 replicas in the local overlay (2 to 5 in the base). Scale-down uses the
default 300-second stabilization window.

## Run of 29 November 2026

07:48:11 to 08:04:11 UTC. `ApiErrorBudgetBurn` never fired or went pending: Prometheus has no
`ALERTS{alertname="ApiErrorBudgetBurn"}` sample in the run, and the 5-minute error ratio stayed `0`
the whole time.

### Pod count

Sampled every 15 seconds with `kubectl get hpa api -n frontdesk` (current replicas, desired
replicas, CPU as a share of the request) and `kubectl get deploy api -n frontdesk` (ready pods). Rows
are shown where a number changed, plus the steady part of the peak.

| Time (UTC) | Load stage | Desired | Ready | CPU / request |
| --- | --- | --- | --- | --- |
| 07:48:11 | Warm-up starts | 1 | 1 | 1% |
| 07:50:59 | Ramp to peak | 2 | 2 | 84% |
| 07:51:30 | Ramp to peak | 3 | 3 | 86% |
| 07:52:31 | Peak | 4 | 4 | 84% |
| 07:53:17 to 07:55:49 | Peak | 4 | 4 | 72% to 77% |
| 07:56:04 | End of peak | 5 | 4 | 82% |
| 07:56:19 | Ramp down | 5 | 5 | 75% |
| 08:02:10 | Quiet afternoon | 4 | 4 | 2% |
| 08:02:26 | Quiet afternoon | 3 | 3 | 2% |
| 08:02:41 | Quiet afternoon | 2 | 2 | 3% |
| 08:03:11 | Quiet afternoon | 1 | 1 | 5% |

The HPA's own events (`kubectl get events -n frontdesk`) give the decision times: new size 2 at
07:50:47, 3 at 07:51:17, 4 at 07:52:17, 5 at 07:56:02, all "cpu resource utilization (percentage of
request) above target"; then 4 at 08:02:02, 3 at 08:02:17, 2 at 08:02:32 and 1 at 08:03:02, "All
metrics below target".

**Scale-up** followed the load within about a minute of each step. Four pods held most of the peak at
72% to 77% of the request. The HPA changes the count only when the ratio to the target is off by
more than 10% (70% x 1.1 = 77%), so it stayed at four. At 07:56 one reading of 82% crossed that line
and the HPA added a fifth pod just as the peak ended: scale-up has no stabilization window, so one
high reading is enough.

**Scale-down** started about 4 minutes after the load fell to 5 iterations per second (07:58) and
6 minutes after the peak ended. The HPA scales in only to the highest replica count it computed in
the last 300 seconds; the ramp down produced lower and lower counts, so they left the window one
after the other and the pods went from 5 to 1 in steps between 08:02 and 08:03.

### Latency and errors

From the k6 summary (client side, through Traefik; the per-check lines and network totals are left
out):

```text
  █ THRESHOLDS
    checks
    ✓ 'rate>0.99' rate=100.00%
    http_req_duration
    ✓ 'p(95)<500' p(95)=4.92ms
    http_req_failed
    ✓ 'rate<0.01' rate=0.00%

  █ TOTAL RESULTS
    checks_total.......: 117860  122.766137/s
    checks_succeeded...: 100.00% 117860 out of 117860
    checks_failed......: 0.00%   0 out of 117860

    http_req_duration..............: avg=3.29ms min=1.96ms med=2.95ms max=86.74ms p(90)=4.45ms p(95)=4.92ms
    http_req_failed................: 0.00%  0 out of 117861
    http_reqs......................: 117861 122.767179/s
    iterations.....................: 98400  102.496079/s
    vus............................: 0      min=0           max=3
    vus_max........................: 20     min=20          max=20

running (16m00.0s), 000/020 VUs, 98400 complete and 0 interrupted iterations
```

From Prometheus (server side, the api's histogram):

| Question | PromQL (evaluated at the end of the run unless stated) | Result |
| --- | --- | --- |
| Requests by status | `sum by (http_response_status_code) (increase(http_server_request_duration_seconds_count{job="frontdesk/api"}[960s]))` | 105,140 `200`, 9,427 `201`, nothing else |
| Request rate at the peak | `sum(increase(http_server_request_duration_seconds_count{job="frontdesk/api"}[4m])) / 240` at 07:56:00 | 290.9 requests/s |
| p95 over the whole run | `histogram_quantile(0.95, sum by (le) (increase(http_server_request_duration_seconds_bucket{job="frontdesk/api"}[960s])))` | 0.0048 s |
| p95 at the peak | the same over `[4m]` at 07:56:00 | 0.0048 s |
| Highest p95 over any 1 minute | `max_over_time(histogram_quantile(0.95, sum by (le) (rate(..._bucket{job="frontdesk/api"}[1m])))[960s:15s])` | 0.0139 s |
| Highest api CPU, all pods | `max_over_time(sum(rate(container_cpu_usage_seconds_total{namespace="frontdesk", container="api"}[1m]))[960s:15s])` | 0.64 cores |
| CPU throttling | throttled periods / all periods for the api containers over the run | 0.09% |

- **Error rate: 0.** No `5xx`, no `409` and no `4xx` at all: every booking was created (`201`) and
  cancelled (`200`).
- **p95 under 5 ms** on both sides, far below the 0.5 s latency SLI. The histogram's first bucket ends
  at 5 ms, so the server-side 0.0048 s reads as "under 5 ms", not as a precise value.
- The api's count (114,567) is a little below k6's (117,861): `increase()` estimates at the edges of
  the window, and requests a removed pod served after its last scrape were never counted.

## What this run does not show

- **Where the api breaks.** The peak needed 0.64 cores across five pods; the wave never pushed the api
  to its limits, the database or Traefik. A test that raises the rate until the SLO is missed is the
  next step.
- **Repeatability.** One run. The laptop also ran Prometheus, Grafana, k6 itself and the rest of the
  cluster on the same CPUs; another run will give somewhat different times.
- **Cost per request.** A one-pod run at a constant 121 requests/s used about 215m CPU, 1.8m per
  request per second; at the peak the five pods used about 2.2m. Burstable CPU on AKS (`B2as_v2`) will
  give different numbers.
