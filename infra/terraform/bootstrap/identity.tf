resource "azurerm_resource_group" "dev" {
  name     = "rg-frontdesk-dev"
  location = azurerm_resource_group.tfstate.location
  tags     = azurerm_resource_group.tfstate.tags
}

resource "azurerm_user_assigned_identity" "pipeline" {
  name                = "id-frontdesk-pipeline"
  resource_group_name = azurerm_resource_group.tfstate.name
  location            = azurerm_resource_group.tfstate.location
  tags                = azurerm_resource_group.tfstate.tags
}

# principal_type avoids lookup failures right after the identity is created.
resource "azurerm_role_assignment" "pipeline_dev_contributor" {
  scope                = azurerm_resource_group.dev.id
  role_definition_name = "Contributor"
  principal_id         = azurerm_user_assigned_identity.pipeline.principal_id
  principal_type       = "ServicePrincipal"
}

# Roles the pipeline may grant or remove, by built-in role definition ID. Without this list
# it could grant Owner or this same administrator role to any principal in the group.
locals {
  pipeline_assignable_role_ids = [
    "ba92f5b4-2d11-453d-a403-e96b0029c9fe", # Storage Blob Data Contributor
    "4633458b-17de-408a-b874-0445c86b69e6", # Key Vault Secrets User
    "b86a8fe4-44ce-4948-aee5-eccb2c155cd7", # Key Vault Secrets Officer
    "4d97b98b-1d4f-4787-a291-c67834d212e7", # Network Contributor
    "b1ff04bb-8a4e-4dc4-8eb5-8693973ce19b", # Azure Kubernetes Service RBAC Cluster Admin
  ]
  pipeline_assignable_role_list = join(", ", local.pipeline_assignable_role_ids)
}

resource "azurerm_role_assignment" "pipeline_dev_rbac_admin" {
  scope                = azurerm_resource_group.dev.id
  role_definition_name = "Role Based Access Control Administrator"
  principal_id         = azurerm_user_assigned_identity.pipeline.principal_id
  principal_type       = "ServicePrincipal"

  condition_version = "2.0"
  condition         = <<-EOT
    (
     (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})
     )
     OR
     (
      @Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.pipeline_assignable_role_list}}
     )
    )
    AND
    (
     (
      !(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})
     )
     OR
     (
      @Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals {${local.pipeline_assignable_role_list}}
     )
    )
  EOT
}

resource "azurerm_role_assignment" "pipeline_tfstate_blob" {
  scope                = azurerm_storage_container.tfstate.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_user_assigned_identity.pipeline.principal_id
  principal_type       = "ServicePrincipal"
}

resource "azurerm_federated_identity_credential" "azure_devops" {
  name                      = "azure-devops-frontdesk"
  audience                  = ["api://AzureADTokenExchange"]
  issuer                    = "https://login.microsoftonline.com/73dfc483-36e7-4b40-8f85-c61c17136c52/v2.0"
  subject                   = "/eid1/c/pub/t/g8Tfc-c2QEuPhcYcFxNsUg/a/rISbSSETf0KqFyZ8ppdXmA/sc/ee888506-1210-4f92-be32-723bd30cd0ed/e20d5b94-5850-4210-a413-0ec85f009e56"
  user_assigned_identity_id = azurerm_user_assigned_identity.pipeline.id
}
