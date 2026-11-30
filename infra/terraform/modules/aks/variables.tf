variable "name" {
  description = "Name of the cluster; also its DNS prefix and the suffix of its control plane identity."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group that holds the cluster and its control plane identity."
  type        = string
}

variable "location" {
  description = "Azure region for the cluster."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant whose users sign in to the cluster."
  type        = string
}

variable "kubernetes_version" {
  description = "Kubernetes minor version for the control plane and the node pool, such as 1.36. AKS picks the newest patch of that minor at creation."
  type        = string

  validation {
    condition     = can(regex("^\\d+\\.\\d+$", var.kubernetes_version))
    error_message = "kubernetes_version must be a minor version such as 1.36, without a patch number."
  }
}

variable "subnet_id" {
  description = "Existing subnet for the node pool."
  type        = string
}

variable "node_vm_size" {
  description = "VM size of the node pool."
  type        = string
}

variable "node_min_count" {
  description = "Lower bound of the cluster autoscaler."
  type        = number
}

variable "node_max_count" {
  description = "Upper bound of the cluster autoscaler. Keep nodes times vCPUs within the regional vCPU quota."
  type        = number
}

variable "node_os_disk_size_gb" {
  description = "Size of each node's managed OS disk, in GB."
  type        = number
}

variable "pod_cidr" {
  description = "Overlay range for pod addresses. Must not overlap the VNet or any network it is connected to."
  type        = string
}

variable "service_cidr" {
  description = "Range for Kubernetes service addresses. Must not overlap the VNet or the pod range."
  type        = string
}

variable "dns_service_ip" {
  description = "Cluster DNS service address, inside service_cidr."
  type        = string
}

variable "api_server_allowed_ip" {
  description = "Single public IPv4 address allowed to reach the API server. Null leaves the API server open to all addresses."
  type        = string
  default     = null
  sensitive   = true

  validation {
    condition     = var.api_server_allowed_ip == null || can(regex("^(\\d{1,3}\\.){3}\\d{1,3}$", var.api_server_allowed_ip))
    error_message = "api_server_allowed_ip must be a single IPv4 address without a prefix length, or null."
  }
}

variable "cluster_admin_object_ids" {
  description = "Entra ID object IDs of users who get Azure Kubernetes Service RBAC Cluster Admin on the cluster."
  type        = set(string)
  default     = []
}

variable "tags" {
  description = "Tags applied to every resource in the module."
  type        = map(string)
  default     = {}
}
