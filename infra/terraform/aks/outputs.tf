output "cluster_name" {
  description = "Name of the cluster, for az aks get-credentials."
  value       = module.aks.name
}

output "kubernetes_version" {
  description = "Kubernetes version, with patch, that AKS is running."
  value       = module.aks.current_kubernetes_version
}

output "node_resource_group" {
  description = "Resource group AKS created for the nodes, load balancer and public IP."
  value       = module.aks.node_resource_group
}

output "oidc_issuer_url" {
  description = "OIDC issuer URL of the cluster."
  value       = module.aks.oidc_issuer_url
}
