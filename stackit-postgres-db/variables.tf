variable "name" {
  description = "Specifies the name of the Postgres instance."
  type        = string
}

variable "admin_user" {
  description = "Specified the name of the Postgres Database Owner and (optionally) a custom Secret Manager path. Example: { name = \"admin\", secret_manager_path = \"custom/path/admin\" }. If secret_manager_path is omitted, a default path is used. If admin_user is not specified, a user with the same name as the instance will be created."
  type = object({
    name                = string
    secret_manager_path = optional(string)
  })
  default = { name = null }
}

variable "database_names" {
  description = "List of database names to create. If empty, defaults to a single database named after the instance."
  type        = set(string)
  default     = []
}

variable "additional_users" {
  description = "List of additional database users to create. Names must be unique. Example: [{ name = \"user1\", secret_manager_path = \"custom/path/user1\" }, { name = \"user2\" }]. If secret_manager_path is omitted for a user, a default path is used."
  type = list(object({
    name                = string
    secret_manager_path = optional(string)
    owner_of            = optional(string)
  }))
  default = []
}

variable "project_id" {
  description = "The ID of the STACKIT project where the database will be created."
  type        = string
}

variable "engine_version" {
  description = "Specifies the postgres version."
  type        = string
  default     = "17"
}

variable "flavor_id" {
  description = "Postgres Flex flavor ID. Format: '<cpu>.<ram>' for 1 replica, '<cpu>.<ram>-replica' for 3 replicas. Examples: \"2.4\", \"2.4-replica\", \"4.16\", \"4.16-replica\"."
  type        = string
}

variable "disk_size" {
  description = "Size of the instance disk volume. Its value range is from 5 GB to 4000 GB."
  type        = number
  validation {
    condition     = var.disk_size >= 5 && var.disk_size <= 4000
    error_message = "The disk_size must be between 5 GB and 4000 GB, inclusive."
  }
}

variable "disk_type" {
  description = "Specifies the storage performance class. e.g. premium-perf6-stackit"
  default     = "premium-perf6-stackit"
  type        = string
}

variable "backup_schedule" {
  description = "Backup schedule in cron format. Defaults to daily at 3am UTC."
  type        = string
  default     = "0 3 * * *"
}

variable "retention_days" {
  description = "Backup retention in days. Must be between 32 and 90."
  type        = number
  default     = 32

  validation {
    condition     = var.retention_days >= 32 && var.retention_days <= 90
    error_message = "retention_days must be between 32 and 90, inclusive."
  }
}

variable "acls" {
  description = "List of ACL IDs to associate with the database instance. This should be the cluster Egress IP Range only!"
  type        = list(string)
}

variable "manage_user_password" {
  description = "Set true to add the user password into the STACKIT Secrets Manager."
  type        = bool
  default     = true
}

variable "secret_manager_instance_id" {
  description = "Instance ID of the STACKIT Secret Manager, in which the database user password will be stored if manage_user_password is true."
  type        = string
  default     = ""
}

variable "kubernetes_namespace" {
  description = "Kubernetes namespace where the External Secret manifest will be applied."
  type        = string
  default     = null
}

variable "external_secret_manifest" {
  description = "Path where the external secret manifest will be stored at"
  type        = string
  default     = null
}

variable "enable_manifest_creation" {
  description = "Set to true to create an External Secret manifest for Kubernetes to access the created credentials."
  type        = bool
  default     = true
}

variable "external_secret_store_name" {
  description = "Name of the Kubernetes SecretStore referenced by the generated ExternalSecret."
  type        = string
  default     = "secret-store"
}

variable "config_map_manifest" {
  description = "Path where the config map manifest will be stored at"
  type        = string
  default     = null
}

variable "metrics_role_id" {
  description = "Organization-wide Role ID for Postgres Flex Prometheus Metrics Reader"
  type        = string
  default     = null
}

variable "metrics_sa_email" {
  description = "Service account email for Postgres Flex Metrics Service Account from STACKIT Platform Project"
  type        = string
  default     = null
}

check "metrics_vars_consistency" {
  assert {
    condition     = (var.metrics_role_id == null) == (var.metrics_sa_email == null)
    error_message = "metrics_role_id and metrics_sa_email must be either both set or both null. If you want to enable metrics access, please provide both values."
  }
}

