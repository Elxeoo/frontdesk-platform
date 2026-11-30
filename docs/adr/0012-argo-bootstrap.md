# ADR-0012: Argo CD bootstrap on AKS with make aks-up, AKS differences as overlays

- **Status:** Accepted
- **Date:** 2026-11-30

## Context

The daily AKS layer ([ADR-0011](0011-aks-daily-layer.md)) creates an empty cluster every day. Argo CD can manage
everything on the cluster, itself included, but something has to install it first, and the CloudNativePG CRDs must
exist before the first sync (the same order `make up` uses on k3d). The cluster has local accounts disabled, so
every Kubernetes call signs in through Entra ID with `kubelogin`. The API server accepts only the operator's IP,
and the pipeline identity has no Kubernetes data plane role.

The platform in Git was written for k3d. A few things differ on AKS: there is no host name for the ingress, the API
server address changes with every cluster, the night audit should write its report to Blob Storage through
Workload Identity, and the local cluster already sends the Telegram alerts and the heartbeat.

## Decision

**Bootstrap.** `make aks-up` runs once per cluster from the operator's workstation, with the AKS kubeconfig file
set on every command so the target cannot reach the local cluster. It fetches the credentials (`az aks
get-credentials` and `kubelogin convert-kubeconfig --login azurecli`), installs the CloudNativePG and Argo CD charts
with the same versions and values as `make up` (plus `platform/argocd/values-aks.yaml`), creates the Grafana admin
Secret and the API server NetworkPolicy, and applies `platform/argocd/root-aks.yaml`. From then on Argo CD manages
itself and everything else from Git.

**One set of apps.** `platform/argocd/apps` becomes a Kustomization. The AKS root (`platform/argocd/aks`) builds on
it and patches only three apps: `frontdesk` points to `deploy/overlays/aks`, `monitoring-config` to
`platform/monitoring/aks`, and `argocd` adds the AKS values file. Every other chart runs with the same version and
values on both clusters, and a version bump in `apps/` reaches both.

**Image digests.** `deploy/overlays/aks` builds on `deploy/overlays/local`, not on `base`. The release bot writes
new digests only into the local overlay ([ADR-0007](0007-promotion-by-digest.md)); AKS runs the same digests with no
change to the bot, and only after the local canary has accepted them.

**AKS differences.**

- The `HTTPRoute` has no host name: the platform is reached through the public IP of Traefik's `LoadBalancer`
  Service, which is new with every cluster. `nsg-aks` admits port 80 only from the operator's IP
  (`AllowHttpFromOperator`, persistent layer); the health checks of `/healthz`, `/readyz` and `/metrics` stay inside
  the cluster, because the route sends only `/api` to the api.
- The database's API server policy is written by `make aks-up` from the address in the `default/kubernetes`
  EndpointSlice. The local overlay's policy, which names the k3d server, is removed. On this cluster a standard
  NetworkPolicy with that address as an `ipBlock` lets a pod reach the API server, and a pod without it times out;
  with the policy in place, both database instances start and report a healthy cluster.
- The night audit runs as the `night-audit` service account, annotated with the client ID of
  `id-frontdesk-night-audit`, and writes `night-audit/<date>.json` to the `night-audit-reports` container
  (`REPORT_TARGET=blob`). Its egress opens HTTPS to the private endpoint subnet and to public addresses for
  Entra ID.
- The `AlertmanagerConfig` with the Telegram and heartbeat receivers is removed.
- Storage needs no change: the AKS default class `default` uses the same Azure Disk CSI driver and
  `StandardSSD_LRS` SKU as `managed-csi`.

## Consequences

**Positive**

- The bootstrap is one command; after it, nothing is applied by hand.
- AKS cannot run an image the local canary has not accepted.
- A chart or policy change needs no AKS-specific edit unless it touches one of the listed differences.

**Negative**

- The API server policy is outside Git: Argo CD does not show it, and if AKS moves the API server to another
  address while the cluster lives, the database loses its API access until the policy is written again with the
  new address.
- The night audit may open HTTPS connections to any public address, not only Entra ID.
- On AKS, a new digest during the day starts a canary with no traffic; the analysis is inconclusive and the
  Rollout pauses until someone sends traffic or promotes it. The first deployment of each day has no stable
  version and starts at full weight.
- Alerts on AKS reach no one; they are visible only in Alertmanager and Grafana.
- The platform does not fit on one `Standard_B2as_v2` node next to the AKS system pods: on the first sync,
  Prometheus waited for CPU and the autoscaler added a second node, so a day on AKS bills two nodes.
- `platform/argocd/apps/kustomization.yaml` must list every new app file, or neither cluster gets it.

## Alternatives considered

- **Terraform Helm provider in the AKS layer.** Rejected: with local accounts disabled the provider needs
  `kubelogin` as an exec plugin on the agent, the pipeline identity would need a Kubernetes role, and the
  Microsoft-hosted agents have no fixed IP for the API server allow list.
- **CiliumNetworkPolicy with `toEntities: kube-apiserver`.** It would keep the API server rule in Git and survive
  an address change. Not chosen: it would be the only Cilium-specific resource in the repository, and a standard
  NetworkPolicy works here.
- **Copies of the changed app files in an AKS directory.** Rejected: two copies of the same app drift apart.
- **An AKS overlay on `base` with its own `images:`.** Rejected: the bot would have to update two overlays, and
  the AKS one could run a digest the canary never saw.
