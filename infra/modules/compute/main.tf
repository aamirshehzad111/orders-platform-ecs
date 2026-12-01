module "ecs_cluster" {
  source  = "terraform-aws-modules/ecs/aws//modules/cluster"
  version = "~> 5.12"

  cluster_name = var.name

  cluster_settings = [{
    name  = "containerInsights"
    value = var.container_insights ? "enabled" : "disabled"
  }]
  create_cloudwatch_log_group = false

  fargate_capacity_providers = {
    FARGATE = {
      default_capacity_provider_strategy = { weight = 100 }
    }
  }
}

module "ecs_service" {
  source  = "terraform-aws-modules/ecs/aws//modules/service"
  version = "~> 5.12"

  for_each = local.ecs_services

  name        = "${var.name}-${each.key}"
  cluster_arn = module.ecs_cluster.arn

  cpu           = each.value.cpu
  memory        = each.value.memory
  desired_count = each.value.desired_count

  enable_autoscaling = false

  deployment_minimum_healthy_percent = 100
  deployment_maximum_percent         = 200
  deployment_circuit_breaker = {
    enable   = true
    rollback = true
  }
  health_check_grace_period_seconds = 30

  container_definitions = {
    (each.key) = {
      image     = "${local.image}/${each.key}:${var.image_tag}"
      essential = true
      user      = each.value.user

      linux_parameters = {
        capabilities = { drop = ["ALL"] }
      }

      port_mappings = [{
        name          = "http"
        containerPort = each.value.port
        protocol      = "tcp"
      }]

      environment = each.value.environment
      secrets     = each.value.secrets

      readonly_root_filesystem = true
      mount_points             = each.value.mount_points

      cloudwatch_log_group_name              = "/ecs/${var.name}/${each.key}"
      cloudwatch_log_group_retention_in_days = var.log_retention_days
    }
  }

  volume = each.value.volume

  load_balancer = {
    alb = {
      target_group_arn = var.target_group_arns[each.key]
      container_name   = each.key
      container_port   = each.value.port
    }
  }

  subnet_ids = var.private_subnet_ids
  security_group_rules = {
    from_alb = {
      type                     = "ingress"
      from_port                = each.value.port
      to_port                  = each.value.port
      protocol                 = "tcp"
      description              = "App traffic only from the ALB"
      source_security_group_id = var.alb_security_group_id
    }
    https_egress = {
      type        = "egress"
      from_port   = 443
      to_port     = 443
      protocol    = "tcp"
      description = "ECR, Secrets Manager, CloudWatch Logs (via NAT)"
      cidr_blocks = ["0.0.0.0/0"]
    }
  }
  task_exec_secret_arns    = each.value.secret_arns
  task_exec_ssm_param_arns = []
}

resource "aws_vpc_security_group_egress_rule" "orders_api_to_mysql" {
  security_group_id            = module.ecs_service["orders-api"].security_group_id
  referenced_security_group_id = var.db_security_group_id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
  description                  = "MySQL to the database only"
}

resource "aws_vpc_security_group_egress_rule" "alb_to_service" {
  for_each = local.ecs_services

  security_group_id            = var.alb_security_group_id
  referenced_security_group_id = module.ecs_service[each.key].security_group_id
  from_port                    = each.value.port
  to_port                      = each.value.port
  ip_protocol                  = "tcp"
  description                  = "ALB to ${each.key} tasks only"
}

resource "aws_vpc_security_group_ingress_rule" "mysql_from_orders_api" {
  security_group_id            = var.db_security_group_id
  referenced_security_group_id = module.ecs_service["orders-api"].security_group_id
  from_port                    = 3306
  to_port                      = 3306
  ip_protocol                  = "tcp"
  description                  = "MySQL from orders-api tasks only"
}

data "aws_iam_policy_document" "github_deploy_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [var.github_oidc_provider_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_host}:sub"
      values   = ["${var.github_sub_prefix}:environment:${var.environment}"]
    }
  }
}

resource "aws_iam_role" "github_deploy" {
  name               = "${var.name}-gha-deploy"
  assume_role_policy = data.aws_iam_policy_document.github_deploy_trust.json
}

data "aws_iam_policy_document" "github_deploy" {
  statement {
    sid       = "TaskDefinitions"
    actions   = ["ecs:DescribeTaskDefinition", "ecs:RegisterTaskDefinition", "ecs:ListTaskDefinitions"]
    resources = ["*"]
  }

  statement {
    sid       = "UpdateThisEnvironmentsServices"
    actions   = ["ecs:DescribeServices", "ecs:UpdateService"]
    resources = [for svc in module.ecs_service : svc.id]
  }

  # One-off migration task (python manage.py migrate) in this cluster only.
  statement {
    sid       = "RunMigrationTask"
    actions   = ["ecs:RunTask"]
    resources = ["arn:aws:ecs:${var.aws_region}:${var.account_id}:task-definition/${var.name}-orders-api:*"]
    condition {
      test     = "ArnEquals"
      variable = "ecs:cluster"
      values   = [module.ecs_cluster.arn]
    }
  }

  statement {
    sid       = "WatchMigrationTask"
    actions   = ["ecs:DescribeTasks"]
    resources = ["arn:aws:ecs:${var.aws_region}:${var.account_id}:task/${var.name}/*"]
  }

  statement {
    sid     = "PassTaskRoles"
    actions = ["iam:PassRole"]
    resources = flatten([
      for svc in module.ecs_service : [svc.task_exec_iam_role_arn, svc.tasks_iam_role_arn]
    ])
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ecs-tasks.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "github_deploy" {
  name   = "ecs-deploy"
  role   = aws_iam_role.github_deploy.id
  policy = data.aws_iam_policy_document.github_deploy.json
}
