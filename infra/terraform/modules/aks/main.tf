resource "azurerm_user_assigned_identity" "cluster" {
  name                = "id-${var.name}"
  resource_group_name = var.resource_group_name
  location            = var.location
  tags                = var.tags
}

# The node subnet lives in the persistent layer's VNet, so the cluster identity needs rights
# on it. A user-assigned identity lets the grant exist before the cluster is created; a
# system-assigned one could only be granted afterwards.
resource "azurerm_role_assignment" "cluster_subnet" {
  scope                = var.subnet_id
  role_definition_name = "Network Contributor"
  principal_id         = azurerm_user_assigned_identity.cluster.principal_id
  principal_type       = "ServicePrincipal"
}

# The allowed IP arrives from a secret pipeline variable at plan time, so the scanner sees
# only the null default. With it unset, sign-in still needs Entra ID.
#trivy:ignore:AZU-0041
resource "azurerm_kubernetes_cluster" "main" {
  name                = var.name
  resource_group_name = var.resource_group_name
  location            = var.location
  dns_prefix          = var.name
  kubernetes_version  = var.kubernetes_version
  sku_tier            = "Free"
  support_plan        = "KubernetesOfficial"

  local_account_disabled            = true
  role_based_access_control_enabled = true
  oidc_issuer_enabled               = true
  workload_identity_enabled         = true

  azure_active_directory_role_based_access_control {
    azure_rbac_enabled = true
    tenant_id          = var.tenant_id
  }

  # Mandatory in AzureRM 5.x. Manual: AKS adds no node pools or VM sizes of its own.
  node_provisioning_profile {
    mode = "Manual"
  }

  api_server_access_profile {
    authorized_ip_ranges = var.api_server_allowed_ip == null ? [] : ["${var.api_server_allowed_ip}/32"]
  }

  identity {
    type         = "UserAssigned"
    identity_ids = [azurerm_user_assigned_identity.cluster.id]
  }

  default_node_pool {
    name                 = "system"
    vm_size              = var.node_vm_size
    orchestrator_version = var.kubernetes_version
    vnet_subnet_id       = var.subnet_id
    auto_scaling_enabled = true
    min_count            = var.node_min_count
    max_count            = var.node_max_count
    os_disk_type         = "Managed"
    os_disk_size_gb      = var.node_os_disk_size_gb

    upgrade_settings {
      max_surge = "10%"
    }

    tags = var.tags
  }

  # Pods get addresses from an overlay range outside the VNet, so the /24 node subnet
  # only has to hold node IPs.
  network_profile {
    network_plugin      = "azure"
    network_plugin_mode = "overlay"
    network_data_plane  = "cilium"
    network_policy      = "cilium"
    load_balancer_sku   = "standard"
    outbound_type       = "loadBalancer"
    pod_cidr            = var.pod_cidr
    service_cidr        = var.service_cidr
    dns_service_ip      = var.dns_service_ip
  }

  tags = var.tags

  depends_on = [azurerm_role_assignment.cluster_subnet]
}

resource "azurerm_role_assignment" "cluster_admin" {
  for_each = var.cluster_admin_object_ids

  scope                = azurerm_kubernetes_cluster.main.id
  role_definition_name = "Azure Kubernetes Service RBAC Cluster Admin"
  principal_id         = each.value
  principal_type       = "User"
}
