variable "vnet_name" {
  description = "Name of the virtual network."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group that holds the network resources."
  type        = string
}

variable "location" {
  description = "Azure region for all network resources."
  type        = string
}

variable "vnet_address_space" {
  description = "Address space of the virtual network, in CIDR notation."
  type        = list(string)
}

variable "aks_subnet_address_prefixes" {
  description = "Address prefixes of the AKS node subnet, in CIDR notation."
  type        = list(string)
}

variable "private_endpoint_subnet_address_prefixes" {
  description = "Address prefixes of the private endpoint subnet, in CIDR notation."
  type        = list(string)
}

variable "private_dns_zone_names" {
  description = "Private DNS zones to create and link to the virtual network, such as privatelink.vaultcore.azure.net."
  type        = set(string)
  default     = []
}

variable "http_allowed_ip" {
  description = "Single public IPv4 address allowed to reach port 80 in the AKS subnet, where the ingress load balancer forwards. Null keeps all inbound internet traffic closed."
  type        = string
  default     = null
  sensitive   = true

  validation {
    condition     = var.http_allowed_ip == null || can(regex("^(\\d{1,3}\\.){3}\\d{1,3}$", var.http_allowed_ip))
    error_message = "http_allowed_ip must be a single IPv4 address without a prefix length, or null."
  }
}
