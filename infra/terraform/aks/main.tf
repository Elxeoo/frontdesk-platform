locals {
  resource_group_name = "rg-frontdesk-dev"
  location            = "austriaeast"

  workload_identity_audience = "api://AzureADTokenExchange"

  tags = {
    project = "frontdesk"
    layer   = "daily"
  }
}

data "azurerm_client_config" "current" {}

# The persistent layer is read through data sources by its fixed names, not through
# terraform_remote_state: this layer never sees the other state file, which also holds the
# operator's IP, and a destroy here cannot reach anything it only reads.
data "azurerm_subnet" "aks" {
  name                 = "snet-aks"
  virtual_network_name = "vnet-frontdesk-dev"
  resource_group_name  = local.resource_group_name
}

data "azurerm_user_assigned_identity" "night_audit" {
  name                = "id-frontdesk-night-audit"
  resource_group_name = local.resource_group_name
}

data "azurerm_user_assigned_identity" "external_secrets" {
  name                = "id-frontdesk-external-secrets"
  resource_group_name = local.resource_group_name
}

module "aks" {
  source = "../modules/aks"

  name                = "aks-frontdesk-dev"
  resource_group_name = local.resource_group_name
  location            = local.location
  tenant_id           = data.azurerm_client_config.current.tenant_id

  # The newest minor CloudNativePG 1.30 supports, and the minor of the local k3d cluster.
  kubernetes_version = "1.36"

  subnet_id = data.azurerm_subnet.aks.id

  # B-series because the subscription's D-series v5 quota is 0. The regional quota is
  # 6 vCPUs, so 3 two-vCPU nodes is the ceiling.
  node_vm_size         = "Standard_B2as_v2"
  node_min_count       = 1
  node_max_count       = 3
  node_os_disk_size_gb = 64

  pod_cidr       = "10.244.0.0/16"
  service_cidr   = "10.0.0.0/16"
  dns_service_ip = "10.0.0.10"

  api_server_allowed_ip    = var.api_server_allowed_ip
  cluster_admin_object_ids = var.cluster_admin_object_id == null ? [] : [var.cluster_admin_object_id]

  tags = local.tags
}

# The issuer URL is new with every cluster, so these credentials are rebuilt with it.
resource "azurerm_federated_identity_credential" "night_audit" {
  name                      = "${module.aks.name}-night-audit"
  audience                  = [local.workload_identity_audience]
  issuer                    = module.aks.oidc_issuer_url
  subject                   = "system:serviceaccount:${var.night_audit_service_account.namespace}:${var.night_audit_service_account.name}"
  user_assigned_identity_id = data.azurerm_user_assigned_identity.night_audit.id
}

resource "azurerm_federated_identity_credential" "external_secrets" {
  name                      = "${module.aks.name}-external-secrets"
  audience                  = [local.workload_identity_audience]
  issuer                    = module.aks.oidc_issuer_url
  subject                   = "system:serviceaccount:${var.external_secrets_service_account.namespace}:${var.external_secrets_service_account.name}"
  user_assigned_identity_id = data.azurerm_user_assigned_identity.external_secrets.id
}
