# ADR-0011: AKS as a daily Terraform layer with a nightly teardown

- **Status:** Accepted
- **Date:** 2026-11-30

## Context

The platform runs on a local k3d cluster and needs the same setup on AKS. A cluster costs money for every hour it
exists, while the network, key vault, storage and workload identities in `infra/terraform/persistent` cost little
and should keep their names and client IDs. The subscription allows 6 regional vCPUs and no D-series v5 vCPUs in
Austria East. Cost data reaches the budget alert up to a day late, so the alert cannot stop a cluster that was
left running over a weekend.

## Decision

**Separate root.** `infra/terraform/aks` has its own state key (`aks.tfstate`) and holds only the cluster, its
control plane identity, two role assignments and the federated credentials. It reads the subnet and the
workload identities of the persistent layer through data sources by their fixed names, not through
`terraform_remote_state`: the layer never reads the other state file, which also holds the operator's IP, and the
names are already a contract in Git.

**Cluster.** Free tier, Kubernetes 1.36 pinned as a minor version (AKS picks the newest patch at creation; a
pinned patch would break the daily rebuild once AKS retires it). One node pool of `Standard_B2as_v2` with the
autoscaler between 1 and 3 nodes, 64 GB managed OS disks.

**Network.** Azure CNI Overlay with the Cilium data plane and Cilium network policy. Nodes take addresses from
`snet-aks` (10.1.0.0/24); pods use the overlay range 10.244.0.0/16 and services 10.0.0.0/16, both outside the
VNet. Outbound traffic leaves through the AKS-managed Standard Load Balancer. The API server stays public, limited
to the operator's IP when the pipeline passes it.

**Identity.** A user-assigned control plane identity gets Network Contributor on `snet-aks` before the cluster is
created; a system-assigned identity would only exist after creation, too late for the grant. Local accounts are
disabled, so every sign-in goes through Entra ID and `kubelogin`, and Kubernetes authorization uses Azure RBAC:
the operator gets Azure Kubernetes Service RBAC Cluster Admin on the cluster. The pipeline gets no data plane
role, because it only calls Azure Resource Manager. OIDC issuer and Workload Identity are on; federated
credentials link `frontdesk/night-audit` and `external-secrets/external-secrets` to the persistent identities.

**Pipelines.** `infra/pipelines/terraform.yml` takes a `layer` parameter. Pushes and pull requests plan the
persistent layer; the AKS layer is planned and applied only from a manual run, with the same `dev` approval
before apply. `infra/pipelines/aks-destroy.yml` destroys the AKS layer on demand and every night at 23:00 UTC
(02:00 in Istanbul). It has no approval: the scheduled run happens when nobody is there to approve it, and a
waiting run would keep the cluster billing until morning. Before applying, it refuses any plan that deletes a
resource type the AKS layer does not own.

**Pipeline rights.** The pipeline identity's Role Based Access Control Administrator assignment carries a
condition: it may create and delete assignments only for the five roles this project grants (Storage Blob Data
Contributor, Key Vault Secrets User, Key Vault Secrets Officer, Network Contributor, Azure Kubernetes Service
RBAC Cluster Admin). It can no longer grant Owner or its own administrator role.

## Consequences

**Positive**

- Destroying the daily layer cannot remove the VNet, vault, storage or identities: they are not in its state.
- A forgotten cluster lives at most until the next 02:00, because the destroy runs on Microsoft-hosted agents and
  does not need the operator's computer to be on.
- No kubeconfig with a static credential exists; access is revoked by removing an Azure role assignment.
- Pod addresses do not consume the /24 node subnet.

**Negative**

- Anything stored in the cluster, including the database, is gone every night.
- A cluster still running at 02:00 is destroyed even if someone is using it; the schedule has to be changed in
  Git to work late.
- The `B2as_v2` nodes are burstable: sustained CPU load drains their credits and slows them down.
- With 3 nodes the regional quota is full, so a surge node during an upgrade would not fit. The pinned minor and
  the daily rebuild avoid in-place upgrades.
- The API server rule follows the operator's IP; when the IP changes, `kubectl` is refused until the pipeline
  applies the layer again.
- The scanner sees only the null default of the allowed IP, so Trivy AZU-0041 is ignored on the cluster resource.

## Alternatives considered

- **One state for both layers**, destroying with `-target`. Rejected: one wrong target or a missed flag deletes
  the persistent layer.
- **`terraform_remote_state` for the persistent outputs.** Rejected: it exposes the whole persistent state to
  this layer and needs new outputs for every value read.
- **Approval on the nightly destroy.** Rejected: at 02:00 nobody approves, and the run would wait while the
  cluster keeps billing.
- **kubenet or Azure CNI with pod subnet.** kubenet is being retired by AKS; pod subnet mode would take pod
  addresses from the VNet.
- **Standard tier.** Rejected: it adds a financially backed SLA this lab does not need, at an hourly price.
