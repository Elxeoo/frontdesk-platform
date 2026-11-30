# Federated credentials are created with AKS in the daily layer, because they need the
# cluster's OIDC issuer URL, which changes with every rebuild.
resource "azurerm_user_assigned_identity" "night_audit" {
  name                = "id-frontdesk-night-audit"
  resource_group_name = local.resource_group_name
  location            = local.location
  tags                = local.tags
}

resource "azurerm_user_assigned_identity" "external_secrets" {
  name                = "id-frontdesk-external-secrets"
  resource_group_name = local.resource_group_name
  location            = local.location
  tags                = local.tags
}

resource "azurerm_role_assignment" "night_audit_reports" {
  scope                = module.storage.container_ids[local.night_audit_container]
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.night_audit.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_role_assignment" "external_secrets_reader" {
  scope                = module.keyvault.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_user_assigned_identity.external_secrets.principal_id
  principal_type       = "ServicePrincipal"
}

# Subscription Owner has no data plane rights in an RBAC vault; this lets the operator
# write secrets from the allowed IP.
resource "azurerm_role_assignment" "operator_secrets_officer" {
  count = var.key_vault_secrets_officer_object_id == null ? 0 : 1

  scope                = module.keyvault.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = var.key_vault_secrets_officer_object_id
  principal_type       = "User"
}
