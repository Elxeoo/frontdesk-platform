output "id" {
  description = "ID of the storage account."
  value       = azurerm_storage_account.main.id
}

output "name" {
  description = "Name of the storage account."
  value       = azurerm_storage_account.main.name
}

output "primary_blob_endpoint" {
  description = "Blob service endpoint of the storage account."
  value       = azurerm_storage_account.main.primary_blob_endpoint
}

output "container_ids" {
  description = "Resource Manager IDs of the blob containers, keyed by container name."
  value       = { for name, container in azurerm_storage_container.main : name => container.id }
}
