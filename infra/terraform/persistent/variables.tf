variable "subscription_id" {
  description = "Azure subscription to deploy into. Set it with the TF_VAR_subscription_id environment variable."
  type        = string
}

variable "key_vault_allowed_ip" {
  description = "Operator's public IPv4 address, allowed through the key vault firewall. Kept out of Git; the pipeline passes it from a secret variable. Null closes the vault's public endpoint."
  type        = string
  default     = null
  sensitive   = true
}

variable "key_vault_secrets_officer_object_id" {
  description = "Entra ID object ID of the operator who writes secrets into the key vault. Null grants no one."
  type        = string
  default     = null
}
