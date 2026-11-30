variable "name" {
  description = "Globally unique name of the storage account (3-24 lowercase letters and digits)."
  type        = string
}

variable "resource_group_name" {
  description = "Resource group that holds the storage account and its private endpoint."
  type        = string
}

variable "location" {
  description = "Azure region for the storage account and its private endpoint."
  type        = string
}

variable "container_names" {
  description = "Blob containers to create in the storage account."
  type        = set(string)
  default     = []
}

variable "private_endpoint_subnet_id" {
  description = "Subnet that holds the blob private endpoint."
  type        = string
}

variable "private_dns_zone_id" {
  description = "ID of the privatelink.blob.core.windows.net private DNS zone."
  type        = string
}

variable "tags" {
  description = "Tags applied to every resource in the module."
  type        = map(string)
  default     = {}
}
