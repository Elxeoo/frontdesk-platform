# FrontDesk Platform

A hotel front-desk application and the platform that runs it: signed container images, policy-as-code,
GitOps delivery, SLO-based canary releases, and Azure infrastructure provisioned with Terraform and
Azure Pipelines.

> **Status:** 1.0.0, a lab project. The application runs on a local Kubernetes cluster and, for a day at
> a time, on AKS, delivered by GitOps from this repository, behind default-deny network policies, with SLO
> alerts that reach a phone, canary releases that stop a bad version on their own, and a database that
> fails over in about 20 seconds. Everything listed under [What works today](#what-works-today) has been
> built and run; what is not is under [Known limitations](#known-limitations). All numbers come from lab
> drills with synthetic traffic.
>
> **Demo video** (3 minutes, captions, no sound):
> [frontdesk-demo.mp4](https://github.com/Elxeoo/frontdesk-platform/releases/download/v1.0.0/frontdesk-demo.mp4)

## Why this project

Before moving into cloud and DevOps, I worked at a hotel front desk. At the desk, two things matter most:
the system has to be up while a guest is standing in front of you, and a bad change must never lose a
reservation.

This project turns that experience into a platform question: how do you ship changes to a front-desk
application often, without putting check-in at risk?

## What works today

| Area | What is in place |
| --- | --- |
| Application | Reception screen, reservation API, nightly audit CronJob (02:00 Europe/Istanbul), PostgreSQL with two instances managed by CloudNativePG; the api scales on CPU with an HPA ([load test](docs/load-test.md)) |
| Pull requests | Lint, a render of every Kustomize directory Argo CD reads, tests against PostgreSQL, and a smoke test of the platform contract on the built images; `main` accepts changes only through a PR with these checks green |
| Images | Multi-stage, non-root images; Trivy blocks fixable CRITICAL and HIGH findings; keyless cosign signatures on the digest; pushed to GHCR |
| Supply chain | Third-party actions pinned to commit SHAs; Dependabot for pip, Docker and GitHub Actions |
| Admission | Kyverno admits our images only when the release workflow on `main` signed them; in the `frontdesk` namespace it also rejects images tagged `latest` and containers without CPU and memory limits, and the namespace enforces the restricted Pod Security Standard |
| Delivery | Argo CD follows `platform/argocd/` (app of apps, including Argo CD itself); sync waves start the database, then migrations, then the api and the screen; a bot PR promotes each new image digest; Argo Rollouts releases a new api version to part of the pods first (20%, then 50%, then all) ([ADR-0009](docs/adr/0009-api-as-rollout.md)) while Prometheus checks the canary pods' error ratio and p95 against the SLO thresholds and aborts on a failure ([canary releases](docs/canary.md)) |
| Traffic | Traefik implements Gateway API; one HTTPRoute serves `frontdesk.localhost` on k3d and Traefik's public IP on AKS, where an NSG rule lets in only the operator's IP |
| Network | The `frontdesk` namespace denies all ingress and egress by default; NetworkPolicies open only DNS, Traefik to the web and api, Prometheus to the api, the app to PostgreSQL, and the CloudNativePG operator and replication paths |
| Observability | kube-prometheus-stack from Argo CD; Prometheus scrapes the api's OpenTelemetry metrics; SLIs, objectives and error budget in [docs/slo.md](docs/slo.md); RED and SLO dashboards loaded into Grafana from Git ([dashboards](docs/slo.md#dashboards)); a Blackbox probe through Traefik catches outages the api cannot see ([edge probe](docs/alerting.md#edge-probe)); paging alerts go to Telegram, and Alertmanager's Watchdog pings an outside heartbeat every minute so a silent alert pipeline is noticed too ([alerting](docs/alerting.md)) |
| Azure | Terraform in three layers, applied by Azure Pipelines through Workload Identity Federation with an approval before apply: a bootstrap (state, budget alert, pipeline identity), a persistent layer (network, Key Vault and Storage reachable only through private endpoints, managed identities) and a daily AKS layer (Free tier, Azure CNI Overlay with Cilium, Entra ID with Azure RBAC and no local accounts) that a scheduled pipeline destroys every night ([ADR-0011](docs/adr/0011-aks-daily-layer.md)). The same app of apps runs the platform on AKS; the nightly audit writes its report to Blob Storage through Workload Identity ([ADR-0012](docs/adr/0012-argo-bootstrap.md)). From the persistent layer alone to the platform working on AKS took 20 minutes 20 seconds ([rebuild](docs/rebuild.md)); [cost so far](docs/cost.md); [AWS mapping](docs/aws-mapping.md) |

## How a change reaches the cluster

1. A pull request runs the checks; it is merged only when they pass.
2. `release.yml` builds both images, scans them, pushes them and signs their digests.
3. Its `promote` job opens a pull request, as a GitHub App, that writes the new digests into
   `deploy/overlays/local`. The same checks run on it.
4. Merging that pull request is the only manual step. It does not trigger another release.
5. Argo CD sees the new digests in Git and rolls out new pods. Kyverno verifies each image's signature
   before the pod is admitted.

An image built and pushed from a laptop never gets that signature, so the cluster rejects it:

![An unsigned image is rejected at admission](docs/demo/unsigned-image-denied.gif)

The reasons for each step are in [ADR-0007](docs/adr/0007-promotion-by-digest.md).

## A bad release stops itself

A release that made a quarter of the api's requests fail was merged on purpose, under load. Argo Rollouts
started it on one pod of five; Prometheus measured that pod's error ratio at 25%, and the Rollout
aborted 91 seconds after the pod was ready, with no one acting. Across all pods 3.7% of requests failed
while it ran, about 0.04% of the 30-day error budget (lab drill, synthetic traffic):

![The canary analysis fails and the Rollout aborts](docs/demo/canary-abort.gif)

Timeline, numbers and what went badly: [postmortem](docs/postmortems/2026-12-01-bad-release-drill.md).
What to do after an abort: [runbook](docs/runbooks/rollout-abort.md).

## The database fails over

In a game day the PostgreSQL primary was stopped under load. When it crashed, CloudNativePG promoted the
replica in about 20 seconds and a reception screen polling five times a second saw 18 seconds of failed
requests. When the primary pod was deleted instead, the outage lasted 170 seconds: the old primary
waited the default three minutes for its clients before the replica could take over. A 15-second limit
brought that case down to 8 seconds (lab drill, synthetic traffic):

![The primary crashes and the replica takes over](docs/demo/db-failover-crash.gif)

The replica is not a backup: it applies a `DROP TABLE` as quickly as the primary does. A `pg_dump` kept
outside the cluster, restored into a new CloudNativePG Cluster next to the live one, brought a dropped
table back in 27 seconds. Report: [game day](docs/postmortems/2026-12-01-db-failover-game-day.md).
Steps, RTO and RPO: [runbook](docs/runbooks/db-failover.md).

## Architecture

The same Git repository drives both clusters: k3d on a laptop, and AKS for a day at a time.

```mermaid
flowchart TB
  rec([Receptionist])
  subgraph cluster["Kubernetes: k3d locally, AKS on Azure"]
    gw["Traefik<br/>Gateway API"]
    subgraph ns["frontdesk namespace: default-deny, restricted pods"]
      web["web<br/>nginx, reception screen"]
      api["api<br/>FastAPI, Argo Rollout"]
      db[("PostgreSQL<br/>CloudNativePG, 2 instances")]
      audit["night-audit<br/>CronJob, 02:00"]
    end
    argo["Argo CD<br/>app of apps"]
    kyv["Kyverno<br/>signatures, pod baseline"]
    ro["Argo Rollouts<br/>canary analysis"]
    mon["Prometheus, Alertmanager,<br/>Grafana, Blackbox"]
  end
  gh[("GitHub<br/>repository, GHCR")]
  sig["Sigstore"]
  tg["Telegram"]
  hc["healthchecks.io"]
  blob[("Azure Blob Storage")]

  rec -->|HTTP| gw
  gw -->|/| web
  gw -->|/api| api
  api -->|SQL| db
  audit -->|SQL| db
  audit -.->|report, on AKS through Workload Identity| blob
  argo -->|pulls desired state| gh
  argo -->|deploys| ns
  kyv -->|verifies image signatures| sig
  ro -->|asks for the canary's error ratio and p95| mon
  mon -->|scrapes| api
  mon -->|paging alerts| tg
  mon -->|Watchdog ping every minute| hc
```

On Azure, Terraform is split into layers that live for different lengths of time:

```mermaid
flowchart LR
  ado["Azure Pipelines<br/>Workload Identity Federation,<br/>approval before apply"]
  subgraph boot["bootstrap: applied once"]
    state[("Terraform state")]
    budget["Budget alert"]
    pid["Pipeline identity"]
  end
  subgraph pers["persistent layer"]
    vnet["VNet and NSGs"]
    kv["Key Vault"]
    st["Storage"]
    pe["Private endpoints<br/>and private DNS"]
    mi["Managed identities"]
  end
  subgraph daily["daily layer: destroyed every night"]
    aks["AKS<br/>Free tier, CNI Overlay + Cilium,<br/>Entra ID + Azure RBAC"]
    fc["Federated credentials"]
  end
  ado --> pers
  ado --> daily
  pe --- kv
  pe --- st
  aks --> vnet
  fc --- mi
```

## Run it locally

Requires Docker, k3d, kubectl and Helm (versions in [docs/versions.md](docs/versions.md)).

```bash
make up
```

When every Argo CD Application reports `Synced` and `Healthy`
(`kubectl get applications -n argocd`), open http://frontdesk.localhost.

Grafana is reachable only through a port-forward:
`kubectl port-forward -n monitoring svc/kube-prometheus-stack-grafana 3000:80`, then http://localhost:3000 as `admin`
with the password from `kubectl get secret -n monitoring grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d`.

Load test: `k6 run load/checkin-wave.js` sends a 16-minute check-in wave through Traefik; the last run is in
[docs/load-test.md](docs/load-test.md).

| Command | What it does |
| --- | --- |
| `make up` | Creates the k3d cluster, installs CloudNativePG and Argo CD with Helm, creates the Grafana admin Secret, and applies the root Application; Argo CD deploys everything else from Git |
| `make telegram-secret` | Asks for the Telegram bot token and stores it as the Secret Alertmanager uses for paging alerts |
| `make heartbeat-secret` | Asks for the healthchecks.io ping URL and stores it as the `alertmanager-heartbeat` Secret; Watchdog pings it every minute |
| `make down` | Deletes the local cluster |
| `make aks-up` | On an AKS cluster created by the pipeline: fetches its credentials into `~/.kube/aks-frontdesk`, installs CloudNativePG and Argo CD, and applies the AKS root Application ([ADR-0012](docs/adr/0012-argo-bootstrap.md)) |
| `make test` | Runs the application tests; database tests are skipped unless `TEST_DATABASE_URL` is set |
| `make lint` | Checks the code with ruff and renders the Kubernetes manifests |

`make test` and `make lint` use the virtual environment in `app/.venv` (setup in
[app/README.md](app/README.md)).

## Repository layout

| Path | Contents |
| --- | --- |
| `app/` | API, nightly audit job, database migrations, application tests |
| `web/` | Reception screen |
| `deploy/` | Kustomize base and overlays for the application |
| `platform/` | Argo CD Applications for the cluster components, Kyverno policies, monitoring values and rules |
| `infra/` | k3d cluster config, Terraform modules and Azure Pipelines definitions |
| `.github/` | GitHub Actions workflows and Dependabot |
| `scripts/` | Smoke test |
| `docs/` | Contracts, architecture diagrams, decision records, runbooks ([triage](docs/runbooks/k8s-triage.md), [rollout abort](docs/runbooks/rollout-abort.md), [database failover](docs/runbooks/db-failover.md)), [postmortems and game days](docs/postmortems/) |

## Decisions

| ADR | Decision |
| --- | --- |
| [0001](docs/adr/0001-repo-location-and-layout.md) | Repository location and layout |
| [0002](docs/adr/0002-merge-strategy.md) | Squash merge for pull requests |
| [0003](docs/adr/0003-terraform-bootstrap.md) | Terraform bootstrap for state, budget and pipeline identity |
| [0004](docs/adr/0004-two-ci-systems.md) | GitHub Actions for the application, Azure Pipelines for the infrastructure |
| [0005](docs/adr/0005-helm-vs-kustomize.md) | Kustomize for our manifests, Helm for third-party software |
| [0006](docs/adr/0006-gateway-api.md) | Gateway API with Traefik instead of Ingress |
| [0007](docs/adr/0007-promotion-by-digest.md) | Promote images by digest through a bot pull request |
| [0008](docs/adr/0008-kyverno-failure-policy.md) | Kyverno blocks new pods when it cannot decide |
| [0009](docs/adr/0009-api-as-rollout.md) | The api runs as an Argo Rollout with replica-based canary steps |
| [0010](docs/adr/0010-key-vault-access.md) | Key Vault without purge protection, reachable from one IP |
| [0011](docs/adr/0011-aks-daily-layer.md) | AKS as a daily Terraform layer with a nightly teardown |
| [0012](docs/adr/0012-argo-bootstrap.md) | Argo CD bootstrap on AKS with `make aks-up`, AKS differences as overlays |

## Next steps

Besides the [known limitations](#known-limitations), the drills left open actions:

- Page sooner when Traefik answers `503` for every request: a 170-second outage in the failover game day
  paged nobody ([game day](docs/postmortems/2026-12-01-db-failover-game-day.md#actions)).
- Notify on a Rollout abort, and decide how many sync retries Argo CD should make before a fix in Git
  can reach the cluster ([postmortem](docs/postmortems/2026-12-01-bad-release-drill.md#actions)).

## Conventions

Commit messages follow [Conventional Commits](https://www.conventionalcommits.org/) (`type(scope): summary`), so the type of each change shows which part of the version number it bumps.

## Known limitations

- **No SBOM attestation.** Images are scanned and signed, but no software bill of materials is generated or attached to them. Cut to fit the project timeline. Next step: generate a CycloneDX SBOM with Trivy in `release.yml` and attach it to the image digest with `cosign attest`.
- **Third-party images are not signature-checked.** Kyverno verifies only `ghcr.io/elxeoo/*`; the images of Argo CD, CloudNativePG and Kyverno itself are trusted through their pinned chart versions. Next step: verify their publishers' cosign signatures where they provide them.
- **Canary weights are shares of pods, not of requests.** Without a traffic router, Traefik spreads requests over stable and canary pods alike, so "20%" is only as precise as the pod count allows: with the one api pod the idle lab runs, the first step is one canary next to one stable pod, about half of the requests ([ADR-0009](docs/adr/0009-api-as-rollout.md)). Next step: weighted routing through the Gateway API `HTTPRoute`, which Argo Rollouts drives through its Gateway API plugin.
- **Cluster secrets are created by hand.** The Telegram token and the heartbeat URL are Kubernetes Secrets made with `make telegram-secret` and `make heartbeat-secret`, not read from Key Vault. Next step: External Secrets Operator with Workload Identity; its identity, role and federated credential already exist ([ADR-0010](docs/adr/0010-key-vault-access.md)).
- **Database backups are taken by hand.** A `pg_dump` stored outside the cluster is restorable ([runbook](docs/runbooks/db-failover.md)), but nothing takes it on a schedule, so nothing bounds how much data a loss can take; on AKS the database is also destroyed every night with the cluster ([ADR-0011](docs/adr/0011-aks-daily-layer.md)). Next step: scheduled backups and WAL archiving to Blob Storage with CloudNativePG's Barman Cloud plugin, restored into each new cluster.

## License

MIT. See [LICENSE](LICENSE).
