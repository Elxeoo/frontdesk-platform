provider "azurerm" {
  features {
    key_vault {
      # Purge protection is off, so a destroyed vault can be purged and its fixed name reused.
      purge_soft_delete_on_destroy    = true
      recover_soft_deleted_key_vaults = true
    }
  }

  # The storage account has shared keys disabled.
  storage_use_azuread = true

  subscription_id = var.subscription_id

  # Bootstrap registers resource providers; the pipeline identity has no rights to.
  resource_provider_registrations = "none"
}
