# Rebuild from the persistent layer

The claim "the infrastructure is defined in code" checked by timing it: from nothing but the persistent
layer (state, network, Key Vault, Storage, identities) to the whole platform working on AKS.

## Run of 2 December 2026

Start: no AKS cluster; the persistent layer applied. End: every Argo CD Application `Synced` and
`Healthy`, the reception screen and the api answering `200` on the public IP, and the smoke test passing
against the api.

| Time (UTC) | Step | Took |
| --- | --- | --- |
| 04:56:36 | `terraform.yml` queued with `layer=aks` | |
| 04:58:37 | Validate and plan done; waiting for the approval of the `dev` environment | 2 min 1 s |
| 05:04:42 | Approved and applied: AKS `Succeeded` with its role assignments and federated credentials | 6 min 5 s |
| 05:06:24 | `make aks-up`: credentials through kubelogin, CloudNativePG and Argo CD with Helm, API server NetworkPolicy, root Application | 1 min 42 s |
| 05:16:49 | Argo CD reports all 12 Applications `Synced` and `Healthy` | 10 min 25 s |
| 05:16:50 | `GET /` and `GET /api/rooms` on Traefik's public IP: `200` | |
| 05:16:56 | `scripts/smoke-test.sh` through a port-forward to the api Service: 10 of 10 checks passed | 7 s |

**Total: 20 minutes 20 seconds**, one human step included (the approval before apply).

Most of the time is Azure creating the cluster and Argo CD installing twelve Applications, the
application itself last, after the database and its migration through the sync waves.

## Steps

1. Azure Pipelines → `terraform.yml` → `layer: aks`; approve the apply.
2. `make aks-up` ([ADR-0012](adr/0012-argo-bootstrap.md)).
3. Wait for `kubectl get applications -n argocd` to show every Application `Synced` and `Healthy`.
4. `kubectl get svc -n traefik` for the public IP; the NSG lets port 80 in from the operator's IP only.

Since 2 December 2026 the persistent layer is destroyed as well ([cost](cost.md)): apply it first with
`layer: persistent`. Its time is not part of the measurement above.

Before a run from a new network: the operator's IP is a pipeline variable (`keyVaultAllowedIp`) used by
the Key Vault rule, the AKS API server's authorized ranges and the NSG. Update it and apply the persistent
layer first; that apply is not part of the time above.
