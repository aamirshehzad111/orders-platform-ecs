locals {
  oidc_host = "token.actions.githubusercontent.com"
  image     = "${var.ecr_registry}/orders-platform"

  ecs_services = {
    orders-api = {
      cpu           = var.ecs_services["orders-api"].cpu
      memory        = var.ecs_services["orders-api"].memory
      desired_count = var.ecs_services["orders-api"].desired_count
      port          = 8000
      user          = "10001" # non-root user from the Dockerfile

      environment = [
        { name = "DB_HOST", value = var.db_host },
        { name = "DB_PORT", value = "3306" },
        { name = "DB_NAME", value = "orders" },
        { name = "LOG_LEVEL", value = "INFO" },
        { name = "GUNICORN_WORKERS", value = "2" },
      ]

      # Injected by ECS at task start from the RDS-managed secret. The password is never in Terraform.
      secrets = [
        { name = "DB_USER", valueFrom = "${var.db_secret_arn}:username::" },
        { name = "DB_PASSWORD", valueFrom = "${var.db_secret_arn}:password::" },
      ]
      secret_arns  = [var.db_secret_arn]
      volume       = { tmp = {} }
      mount_points = [{ sourceVolume = "tmp", containerPath = "/tmp" }]
    }

    notify-svc = {
      cpu           = var.ecs_services["notify-svc"].cpu
      memory        = var.ecs_services["notify-svc"].memory
      desired_count = var.ecs_services["notify-svc"].desired_count
      port          = 3000
      user          = "1000" # the "node" user from the Dockerfile

      environment = [
        { name = "PORT", value = "3000" },
      ]

      secrets      = []
      secret_arns  = []
      volume       = {}
      mount_points = []
    }
  }
}
