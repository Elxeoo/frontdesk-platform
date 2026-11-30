variable "subscription_id" {
  description = "Azure subscription to deploy into. Set it with the TF_VAR_subscription_id environment variable."
  type        = string
}

variable "api_server_allowed_ip" {
  description = "Operator's public IPv4 address, allowed to reach the API server. Kept out of Git; the pipeline passes it from a secret variable. Null leaves the API server open to all addresses."
  type        = string
  default     = null
  sensitive   = true
}

variable "cluster_admin_object_id" {
  description = "Entra ID object ID of the operator who gets cluster admin rights inside Kubernetes. Null grants no one."
  type        = string
  default     = null
}

variable "night_audit_service_account" {
  description = "Kubernetes service account of the night audit job, which signs in as id-frontdesk-night-audit."
  type = object({
    namespace = string
    name      = string
  })
  default = {
    namespace = "frontdesk"
    name      = "night-audit"
  }
}

variable "external_secrets_service_account" {
  description = "Kubernetes service account of External Secrets Operator, which signs in as id-frontdesk-external-secrets."
  type = object({
    namespace = string
    name      = string
  })
  default = {
    namespace = "external-secrets"
    name      = "external-secrets"
  }
}
