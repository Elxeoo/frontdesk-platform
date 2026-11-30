# ADR-0010: Key Vault without purge protection, reachable from one IP

- **Status:** Accepted
- **Date:** 2026-11-30

## Context

The persistent Terraform layer (`infra/terraform/persistent`) adds a key vault, `kv-frontdesk-elxeoo`, for secrets
the platform reads on AKS, starting with the Telegram bot token for Alertmanager. The name is fixed in Git so the
vault URI stays the same across rebuilds of the AKS layer. Vault names are globally unique, and a deleted vault
keeps its name reserved while it sits in soft delete.

Secrets are not written by Terraform: anything Terraform writes is stored in plain text in the state file, and the
Microsoft-hosted pipeline agents cannot reach a private endpoint. The operator writes secrets from a workstation
with `az keyvault secret set`. Microsoft-hosted agents have no fixed IP, and the workstation is outside the VNet.

## Decision

- **Authorization:** Azure RBAC (`rbac_authorization_enabled = true`), no access policies. The External Secrets
  identity gets Key Vault Secrets User on the vault; the operator gets Key Vault Secrets Officer when
  `key_vault_secrets_officer_object_id` is set. Subscription Owner alone has no data plane rights in an RBAC vault.
- **Deletion:** soft delete with the minimum retention of 7 days and purge protection off. The provider purges the
  vault when Terraform destroys it (`purge_soft_delete_on_destroy`) and recovers a soft-deleted vault of the same
  name instead of failing (`recover_soft_deleted_key_vaults`). Trivy's AZU-0016 is ignored on the resource with
  this ADR as the reason.
- **Network:** firewall default action Deny, no trusted-service bypass. The cluster reaches the vault through a
  private endpoint in `snet-private-endpoints`, resolved by the `privatelink.vaultcore.azure.net` zone linked to
  the VNet. One public IPv4 address, the operator's, is allowed so secrets can be written from the workstation. The
  address comes from the secret pipeline variable `keyVaultAllowedIp` and is never committed. When the variable is
  not set, public network access is disabled and only the private endpoint works.

## From the vault into the cluster: not built yet

The planned path is External Secrets Operator on AKS. Its service account `external-secrets/external-secrets` signs
in as `id-frontdesk-external-secrets` through Workload Identity; the identity, its Key Vault Secrets User role and
the federated credential already exist in Terraform. A `ClusterSecretStore` would point at the vault's URI, and an
`ExternalSecret` would write `alertmanager-telegram` in `monitoring` from a vault secret and refresh it on an
interval, so a rotated token reaches the cluster without anyone running `kubectl`.

It is not installed yet. On AKS nothing reads the token: the local cluster sends the Telegram alerts and the
heartbeat, and the AKS overlay leaves that routing out so messages are not doubled
([ADR-0012](0012-argo-bootstrap.md)). On k3d there is no Workload Identity, so the operator would need a client
secret to sign in to the vault, which is one more secret to keep by hand. Until AKS sends the alerts, the token stays
in a Secret created by hand with `make telegram-secret`.

## Consequences

**Positive**

- Pods resolve the vault to a private IP; requests from any other network are refused by the firewall.
- Secrets never appear in Git or in Terraform state.
- The persistent layer can be destroyed and rebuilt under the same names without waiting for retention to end.

**Negative**

- During the 7 days of soft delete, anyone with purge rights can remove a deleted vault for good. The only secret
  planned today, the Telegram token, can be reissued from Telegram.
- Purging is a subscription-scope action. The pipeline identity holds rights only on `rg-frontdesk-dev`, so a
  destroy from the pipeline is expected to leave the purge to the operator (`az keyvault purge`). Not tested yet.
- The operator's home IP can change. Until the variable is updated and the pipeline applies, writes from the
  workstation are refused.
- The allowed IP is stored in the plan artifact of each pipeline run.

## Alternatives considered

- **Purge protection on.** Rejected: a deleted vault would hold its name for at least 7 days and could not be
  purged early, so a rebuilt persistent layer would need a new name and new configuration.
- **No public access at all.** Rejected for now: writing a secret would need a machine inside the VNet (a VM, a
  self-hosted agent or a pod with a tool image) for a task done a few times in the project.
- **Write secrets with Terraform.** Rejected: the value would be stored in plain text in the state file.
- **Access policies instead of RBAC.** Rejected: the legacy model grants rights per vault only, and it is managed
  apart from the Azure RBAC assignments the rest of the project uses.
