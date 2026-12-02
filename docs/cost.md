# Cost

What the Azure part of the lab has cost, from Cost Management (actual cost, USD). Cost data arrives up to
a day late, so the most recent day is missing or incomplete.

## Until 2 December 2026

1 November to 1 December 2026, by service:

| Service | Cost | What it is |
| --- | --- | --- |
| Virtual Network | $0.66 | The two private endpoints (Key Vault and Blob), billed per hour while they exist |
| Virtual Machines | $0.49 | AKS nodes (`Standard_B2as_v2`) during the first AKS day, 30 November |
| Azure DNS | $0.04 | The two private DNS zones |
| Storage | $0.01 | Terraform state and the night audit reports |
| Load Balancer, Key Vault, bandwidth | below $0.01 | |
| **Total** | **$1.20** | |

By day: $0.71 on 30 November (the AKS run and the first hours of the private endpoints) and $0.49 on
1 December, with no AKS cluster at all.

## What keeps running

The daily AKS layer costs only while it exists: on 30 November about $0.18 per hour with two nodes,
and the [rebuild](rebuild.md) on 2 December needed it for about 20 minutes. It is destroyed every night
by a scheduled pipeline ([ADR-0011](adr/0011-aks-daily-layer.md)).

The persistent layer does not stop. Its cost is almost entirely the two private endpoints: about $0.48
per day, $15 per month, more than the AKS layer costs in a typical working day. The subscription budget
alert is set at $50 per month.

## Since 2 December 2026

After the 1.0.0 release the persistent layer was destroyed (22 resources, with Terraform from its own
state). Only the bootstrap remains: the Terraform state storage account, the pipeline identity and the
budget alert, which cost cents per month. To show the platform on Azure again, apply the persistent
layer first, then the AKS layer ([rebuild](rebuild.md)); the Telegram token has to be written into the new
Key Vault again.
