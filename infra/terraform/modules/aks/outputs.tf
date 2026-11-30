output "id" {
  description = "ID of the cluster."
  value       = azurerm_kubernetes_cluster.main.id
}

output "name" {
  description = "Name of the cluster."
  value       = azurerm_kubernetes_cluster.main.name
}

output "oidc_issuer_url" {
  description = "OIDC issuer URL of the cluster, for federated identity credentials."
  value       = azurerm_kubernetes_cluster.main.oidc_issuer_url
}

output "current_kubernetes_version" {
  description = "Kubernetes version, with patch, that AKS is running."
  value       = azurerm_kubernetes_cluster.main.current_kubernetes_version
}

output "node_resource_group" {
  description = "Resource group AKS created for the nodes, load balancer and public IP."
  value       = azurerm_kubernetes_cluster.main.node_resource_group
}
