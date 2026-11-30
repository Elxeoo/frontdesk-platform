variable "name" {
  description = "Globally unique name of the key vault (3-24 characters)."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group that holds the key vault and its private endpoint."
  type        = string
}

variable "location" {
  description = "Azure region for the key vault and its private endpoint."
  type        = string
}

variable "tenant_id" {
  description = "Entra ID tenant that authenticates requests to the key vault."
  type        = string
}

variable "allowed_ip" {
  description = "Single public IPv4 address allowed through the vault firewall. Null closes the public endpoint."
  type        = string
  default     = null
  sensitive   = true

  validation {
    condition     = var.allowed_ip == null || can(regex("^(\\d{1,3}\\.){3}\\d{1,3}$", var.allowed_ip))
    error_message = "allowed_ip must be a single IPv4 address without a prefix length, or null."
  }
}

variable "private_endpoint_subnet_id" {
  description = "Subnet that holds the vault's private endpoint."
  type        = string
}

variable "private_dns_zone_id" {
  description = "ID of the privatelink.vaultcore.azure.net private DNS zone."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource in the module."
  type        = map(string)
  default     = {}
}
