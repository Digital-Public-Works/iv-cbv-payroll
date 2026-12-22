variable "additional_domains" {
  type        = list(string)
  description = "Any additional domains also register DNS records to point to the load balancer."
  default     = []
}

variable "app_name" {
  type = string
}

variable "certificate_arn" {
  type        = string
  description = "The ARN of the certificate to use for the application"
  default     = null
}

variable "default_region" {
  description = "default region for the project"
  type        = string
}

variable "domain_name" {
  type        = string
  description = "The fully qualified domain name for the application"
  default     = null
}

variable "enable_command_execution" {
  type        = bool
  description = "Enables the ability to manually execute commands on running service containers using AWS ECS Exec"
  default     = false
}

variable "enable_https" {
  type        = bool
  description = "Whether to enable HTTPS for the application"
  default     = false
}

variable "enable_identity_provider" {
  type        = bool
  description = "Enables identity provider"
  default     = false
}

variable "enable_notifications" {
  type        = bool
  description = "Enables notifications"
  default     = false
}

variable "environment" {
  description = "name of the application environment (e.g. dev, staging, prod)"
  type        = string
}

variable "extra_identity_provider_callback_urls" {
  type        = list(string)
  description = "List of additional URLs that the identity provider will redirect the user to after a successful sign-in. Used for local development."
  default     = []
}

variable "extra_identity_provider_logout_urls" {
  type        = list(string)
  description = "List of additional URLs that the identity provider will redirect the user to after signing out. Used for local development."
  default     = []
}

variable "has_database" {
  type = bool
}

variable "has_incident_management_service" {
  type = bool
}

variable "network_name" {
  description = "Human readable identifier of the network / VPC"
  type        = string
}

variable "newrelic_account_id" {
  description = "NewRelic Account ID"
  type        = string
}

variable "project_name" {
  type = string
}

variable "service_cpu" {
  type    = number
  default = 256
}

variable "service_desired_instance_count" {
  type    = number
  default = 1
}

variable "shoryuken_desired_instance_count" {
  type        = number
  description = "Number of Shoryuken worker instances to run"
  default     = 1
}

variable "service_max_instance_count" {
  type        = number
  description = "Web autoscaling ceiling; service_desired_instance_count is the floor. Null leaves web autoscaling off."
  default     = null
}

variable "shoryuken_max_instance_count" {
  type        = number
  description = "Worker autoscaling ceiling; shoryuken_desired_instance_count is the floor. Null leaves worker autoscaling off."
  default     = null
}

variable "service_scale_to_zero_idle_hours" {
  type        = number
  description = "Scale web and worker to 0 tasks after this many hours with no CBV flows started or invitations created; a request to a user-facing path wakes them. Replaces autoscaling (capacity is 0 or 1). Null leaves it off."
  default     = null
}

variable "service_memory" {
  type    = number
  default = 512
}

variable "service_override_extra_environment_variables" {
  type        = map(string)
  description = <<EOT
    Map that overrides the default extra environment variables defined in environment-variables.tf.
    Map from environment variable name to environment variable value
  EOT
  default     = {}
}

variable "database_snapshot_identifier" {
  description = "Specifies whether or not to create this cluster from a snapshot. You can use either the name or ARN when specifying a DB cluster snapshot, or the ARN when specifying a DB snapshot."
  default     = null
  nullable    = true
}

variable "database_serverless_min_capacity" {
  description = "The minimum capacity for the Aurora Serverless cluster in ACUs (Aurora Capacity Units)"
  type        = number
  default     = 0.5
}

variable "database_serverless_max_capacity" {
  description = "The maximum capacity for the Aurora Serverless cluster in ACUs (Aurora Capacity Units)"
  type        = number
  default     = 1.0
}
variable "backup_retention_period" {
  description = "Number of days to retain automated backups (RDS minimum is 1)."
  type        = number
  default     = 1
}

variable "enable_aws_backup" {
  description = "Whether to enable AWS Backup for the database."
  type        = bool
  default     = false
}

variable "admin_api" {
  description = <<EOT
    Turns on the partner-config admin API for the vmi-admin portal: the service
    secret (SSM /service/<app>-<env>/admin-api-service-secret, created by hand
    first), the settings write policy, and the private API gateway
    (modules/admin-api-gateway). Null leaves the admin API off.

    settings_writable: true in demo; false in prod (settings change only by promotion).
    portal_task_role_arn: the portal's ECS task role (vmi-admin/infra/identity).
    source_vpc_endpoint_id: null creates the execute-api endpoint in this VPC (prod,
      the portal's VPC); set it to prod's endpoint id for demo.
    invoker_external_id_param: cross-account only (demo): SSM parameter holding the
      ExternalId the portal sends when it assumes the invoker role.
    shared_invoker_role_arn: another environment in demo's account (a11y): demo's
      invoker role, which the portal already assumes, may call this API too. Not
      with invoker_external_id_param.
    shared_nlb: another environment in the same VPC (a11y, in demo's): use that
      environment's NLB and VPC link (name: its service name, e.g. app-demo) on a
      listener port of its own, instead of creating an NLB.
  EOT
  type = object({
    settings_writable         = bool
    portal_task_role_arn      = string
    source_vpc_endpoint_id    = optional(string)
    invoker_external_id_param = optional(string)
    shared_invoker_role_arn   = optional(string)
    shared_nlb = optional(object({
      name = string
      port = number
    }))
  })
  default = null
}
