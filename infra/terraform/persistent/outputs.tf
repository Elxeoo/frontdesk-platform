output "key_vault_uri" {
  description = "Data plane URI of the key vault."
  value       = module.keyvault.vault_uri
}

output "night_audit_container_url" {
  description = "Blob container URL for night audit reports (REPORT_CONTAINER_URL)."
  value       = "${module.storage.primary_blob_endpoint}${local.night_audit_container}"
}

output "night_audit_client_id" {
  description = "Client ID of the night audit managed identity, for the Workload Identity service account annotation."
  value       = azurerm_user_assigned_identity.night_audit.client_id
}

output "external_secrets_client_id" {
  description = "Client ID of the External Secrets managed identity, for the Workload Identity service account annotation."
  value       = azurerm_user_assigned_identity.external_secrets.client_id
}
