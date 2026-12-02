# Azure to AWS mapping

How each Azure part of this platform would map to AWS, and what would not change. Not built on AWS.

| Layer | Azure, as built here | AWS equivalent | What changes |
| --- | --- | --- | --- |
| State | Storage account + container, Entra ID auth (`use_azuread_auth`) | S3 bucket with versioning, S3 native state locking (`use_lockfile`) | Backend block; access through an IAM role instead of a data-plane role |
| Budget | `azurerm_consumption_budget_subscription` | AWS Budgets (`aws_budgets_budget`) | Same idea, alerts by e-mail |
| Pipeline identity | Azure Pipelines, Workload Identity Federation to a user-assigned managed identity | OIDC provider for the CI system, IAM role assumed with web identity | Trust policy on the role instead of a federated credential |
| Network | VNet, subnets, NSGs | VPC, subnets, security groups | EKS wants subnets in at least two Availability Zones |
| Secrets | Key Vault, RBAC, network rule for one IP | Secrets Manager (keys in KMS) | The one-IP rule becomes a resource policy condition (`aws:SourceIp`, `aws:SourceVpce`) instead of a network rule |
| Object storage | Storage account, shared keys off, Entra ID access | S3 bucket, Block Public Access, bucket policy | |
| Private access | Private Endpoints + Private DNS zones linked to the VNet | Interface VPC endpoints (PrivateLink) with private DNS; a gateway endpoint for S3 | DNS comes with the endpoint instead of a separate zone and link |
| Kubernetes | AKS, Free tier, Azure CNI Overlay with Cilium | EKS with the Amazon VPC CNI (or Cilium) | The EKS control plane is billed per hour; AKS Free tier is not |
| Cluster access | Entra ID + Azure RBAC for Kubernetes, local accounts off, `kubelogin` | IAM + EKS access entries, `aws eks get-token` | |
| Pod identity | Workload Identity: ServiceAccount, federated credential, managed identity | EKS Pod Identity (or IRSA): ServiceAccount, IAM role | The role is attached to the ServiceAccount through the association, not an annotation with a client ID |
| Load balancer | Traefik `LoadBalancer` Service, Azure Standard Load Balancer, NSG rule for one IP | Network Load Balancer through the AWS Load Balancer Controller, `loadBalancerSourceRanges` | One more controller to install |
| Disks | Default storage class (Azure Disk CSI) | EBS CSI driver add-on and a `gp3` StorageClass | The add-on and the StorageClass have to be created; the database asks for the default class |
| Cost | Cost Management | Cost Explorer | |

**Unchanged on AWS:** everything Argo CD deploys from `platform/` and `deploy/`: Argo CD itself, Kyverno and
its policies, CloudNativePG, Traefik with the Gateway API, kube-prometheus-stack and the SLO rules, Argo
Rollouts and the canary analysis, the application, its NetworkPolicies and the bot-promoted image digests.
Only an `overlays/eks` would differ from `overlays/aks`: the API server address for the database's
NetworkPolicy and the night audit's ServiceAccount identity.
