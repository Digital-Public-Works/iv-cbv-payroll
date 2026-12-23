module "prod_config" {
  source                          = "./env-config"
  project_name                    = local.project_name
  app_name                        = local.app_name
  default_region                  = module.project_config.default_region
  environment                     = "prod"
  network_name                    = "prod"
  domain_name                     = "verifymyincome.org"
  enable_https                    = true
  has_database                    = local.has_database
  has_incident_management_service = local.has_incident_management_service
  enable_identity_provider        = local.enable_identity_provider


  database_serverless_min_capacity = 1.0
  database_serverless_max_capacity = 5.0
  backup_retention_period          = 7
  enable_aws_backup                = true

  # These numbers are a starting point based on this article
  # Update the desired instance size and counts based on the project's specific needs
  # https://conchchow.medium.com/aws-ecs-fargate-compute-capacity-planning-a5025cb40bd0
  service_cpu                      = 1024
  service_memory                   = 4096
  service_desired_instance_count   = 1
  shoryuken_desired_instance_count = 2

  # Autoscaling: the desired counts above are the floor. Web scales on
  # application requests per task and Puma thread use, with the load
  # balancer's request count and CPU as backstops (see
  # infra/modules/service/autoscaling.tf); 3 tasks covers the planned growth
  # with margin, per load testing. Workers scale on queue backlog and CPU.
  service_max_instance_count   = 3
  shoryuken_max_instance_count = 6

  # Create DNS records for these `additional_domains` in the default hosted
  # zone (this is necessary to support CBV agency subdomains).
  additional_domains = ["*.verifymyincome.org"]

  # Enables ECS Exec access for debugging or jump access.
  # Defaults to `false`. Uncomment the next line to enable.
  # ⚠️ Warning! It is not recommended to enable this in a production environment.
  # enable_command_execution = true

  # NewRelic configuration for metrics
  newrelic_account_id = "7001719"

  # Partner-config admin API for the vmi-admin portal (settings change only by
  # promotion from demo). Creates the execute-api endpoint the portal uses for
  # both environments. Needs SSM /service/app-prod/admin-api-service-secret.
  admin_api = {
    settings_writable    = false
    portal_task_role_arn = "arn:aws:iam::850027065051:role/vmi-admin-task"
  }
}
