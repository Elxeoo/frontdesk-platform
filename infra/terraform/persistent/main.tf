locals {
  resource_group_name = "rg-frontdesk-dev"
  location            = "austriaeast"

  key_vault_dns_zone = "privatelink.vaultcore.azure.net"
  blob_dns_zone      = "privatelink.blob.core.windows.net"

  night_audit_container = "night-audit-reports"

  tags = {
    project = "frontdesk"
    layer   = "persistent"
  }
}

data "azurerm_client_config" "current" {}

module "network" {
  source = "../modules/network"

  vnet_name           = "vnet-frontdesk-dev"
  resource_group_name = local.resource_group_name
  location            = local.location

  vnet_address_space                       = ["10.1.0.0/16"]
  aks_subnet_address_prefixes              = ["10.1.0.0/24"]
  private_endpoint_subnet_address_prefixes = ["10.1.1.0/27"]

  private_dns_zone_names = [local.key_vault_dns_zone, local.blob_dns_zone]

  http_allowed_ip = var.key_vault_allowed_ip
}

module "keyvault" {
  source = "../modules/keyvault"

  name                = "kv-frontdesk-elxeoo"
  resource_group_name = local.resource_group_name
  location            = local.location
  tenant_id           = data.azurerm_client_config.current.tenant_id
  allowed_ip          = var.key_vault_allowed_ip

  private_endpoint_subnet_id = module.network.private_endpoint_subnet_id
  private_dns_zone_id        = module.network.private_dns_zone_ids[local.key_vault_dns_zone]

  tags = local.tags
}

module "storage" {
  source = "../modules/storage"

  name                = "stfrontdeskelxeoo"
  resource_group_name = local.resource_group_name
  location            = local.location
  container_names     = [local.night_audit_container]

  private_endpoint_subnet_id = module.network.private_endpoint_subnet_id
  private_dns_zone_id        = module.network.private_dns_zone_ids[local.blob_dns_zone]

  tags = local.tags
}
