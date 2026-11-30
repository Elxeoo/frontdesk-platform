# Tool versions

Versions used to build and run this project. Updated when a tool is upgraded.

| Tool | Version | Recorded | Note |
| --- | --- | --- | --- |
| Kubernetes (k3s) | v1.36.6+k3s1 | 2026-11-13 | Local cluster image, pinned in `infra/k3d/cluster.yaml`; newest minor CloudNativePG 1.30 supports; GA on AKS |
| Kubernetes (AKS) | 1.36 (newest patch 1.36.5 in Austria East) | 2026-11-30 | Minor pinned in `infra/terraform/aks/main.tf`; AKS picks the patch at creation (`az aks get-versions -l austriaeast`) |
| Cilium (AKS) | v1.19.10 (image `cilium-distroless:v1.19.10-261107`) | 2026-11-30 | Installed and upgraded by AKS (`network_data_plane = "cilium"`); enforces the NetworkPolicies on AKS |
| Azure CLI | 2.90.0 | 2026-11-30 | Inside WSL; `make aks-up` fetches the AKS credentials with it |
| kubectl | v1.37.2 | 2026-11-12 | Within ±1 minor of the cluster |
| Kustomize | v5.8.1 | 2026-11-12 | Built into kubectl |
| k3d | v5.9.0 | 2026-11-12 | |
| Docker Engine | 29.1.3 | 2026-11-03 | Inside WSL |
| Helm | 3.22.0 | 2026-11-03 | |
| Terraform | 1.17.1 | 2026-11-04 | |
| AzureRM provider | 5.14.0 | 2026-11-14 | Constraint `~> 5.0`; exact version in `infra/terraform/bootstrap/.terraform.lock.hcl` |
| gh | 2.103.3 | 2026-11-04 | |
| Trivy | 0.76.1 | 2026-11-04 | |
| k9s | 0.51.0 | 2026-11-04 | |
| kubelogin | 0.2.22 | 2026-11-04 | |
| TFLint | 0.65.0 | 2026-11-04 | |
| k6 | 2.3.0 | 2026-11-04 | |
| kubectl-cnpg | 1.30.1 | 2026-11-04 | |
| kubectl-argo-rollouts | 1.10.1 | 2026-11-04 | One patch behind the controller; 1.10.2 only rebuilds with a newer Go for a security fix |
| cosign | 3.1.4 | 2026-11-11 | |
| uv | 0.13.10 | 2026-11-30 | Regenerates the hashed `app/requirements*.txt` (command in each file header) |
| CloudNativePG operator | 1.30.1 (Helm chart 0.29.1) | 2026-11-13 | Supports Kubernetes 1.34–1.36; chart pinned in `platform/argocd/apps/cnpg.yaml` and `Makefile` |
| PostgreSQL | 18.6 | 2026-11-13 | `ghcr.io/cloudnative-pg/postgresql:18.6-system-trixie` |
| Argo CD | v3.6.1 (Helm chart 10.18.0) | 2026-11-18 | Chart pinned in `platform/argocd/apps/argocd.yaml` and `Makefile`; requires Kubernetes 1.25 or newer |
| Traefik | v3.7.19 (Helm chart 42.4.1) | 2026-11-21 | Chart pinned in `platform/argocd/apps/traefik.yaml`; requires Kubernetes 1.30 or newer |
| Gateway API CRDs | v1.6.3 (standard channel) | 2026-11-21 | Pinned in `platform/argocd/apps/gateway-api.yaml`; the version Traefik v3.7 documents support for (v1.7.0 is newer) |
| kube-prometheus-stack | Helm chart 94.2.1 (Prometheus Operator v0.95.2, Prometheus v3.16.0, Alertmanager v0.35.1, Grafana 13.3.2, kube-state-metrics v2.20.0) | 2026-11-29 | Chart pinned in `platform/argocd/apps/kube-prometheus-stack.yaml`; requires Kubernetes 1.25 or newer |
| Blackbox exporter | v0.29.1 (Helm chart prometheus-blackbox-exporter 12.0.0) | 2026-11-29 | Chart pinned in `platform/argocd/apps/blackbox-exporter.yaml`; since 12.0.0 the default pod meets the restricted Pod Security Standard; requires Kubernetes 1.21 or newer |
| Argo Rollouts | v1.10.2 (Helm chart argo-rollouts 2.43.12) | 2026-11-29 | Chart pinned in `platform/argocd/apps/argo-rollouts.yaml`; 1.10.2 is a security release (Go 1.26.10); 1.11.0 is still a release candidate |
| Kyverno | v1.19.2 (Helm chart 3.9.2) | 2026-11-30 | Chart pinned in `platform/argocd/apps/kyverno.yaml`; reports-controller memory raised from the chart's 128Mi limit |
