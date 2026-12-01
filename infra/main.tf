locals {
  name = "${var.project}-${var.environment}"
}

data "aws_caller_identity" "current" {}

locals {
  github_oidc_provider_arn = "arn:aws:iam::${data.aws_caller_identity.current.account_id}:oidc-provider/token.actions.githubusercontent.com"
}

module "networking" {
  source = "./modules/networking"

  name               = local.name
  vpc_cidr           = var.vpc_cidr
  azs                = var.azs
  public_subnets     = var.public_subnets
  private_subnets    = var.private_subnets
  database_subnets   = var.database_subnets
  single_nat_gateway = var.single_nat_gateway
}

locals {
  ecr_registry = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com"
}

module "alb" {
  source = "./modules/alb"

  name                = local.name
  environment         = var.environment
  vpc_id              = module.networking.vpc_id
  vpc_cidr            = module.networking.vpc_cidr
  public_subnet_ids   = module.networking.public_subnet_ids
  domain_name         = var.domain_name
  route53_zone_id     = var.route53_zone_id
  deletion_protection = var.deletion_protection
}

module "database" {
  source = "./modules/database"

  name                  = local.name
  vpc_id                = module.networking.vpc_id
  db_subnet_group_name  = module.networking.database_subnet_group_name
  instance_class        = var.db_instance_class
  allocated_storage     = var.db_allocated_storage
  multi_az              = var.db_multi_az
  backup_retention_days = var.db_backup_retention_days
  deletion_protection   = var.deletion_protection
  log_retention_days    = var.log_retention_days
}

module "compute" {
  source = "./modules/compute"

  name               = local.name
  environment        = var.environment
  aws_region         = var.aws_region
  account_id         = data.aws_caller_identity.current.account_id
  private_subnet_ids = module.networking.private_subnet_ids

  alb_security_group_id = module.alb.security_group_id
  target_group_arns = {
    orders-api = module.alb.target_group_arns["orders-api"]
    notify-svc = module.alb.target_group_arns["notify-svc"]
  }

  ecr_registry       = local.ecr_registry
  image_tag          = var.image_tag
  ecs_services       = var.ecs_services
  container_insights = var.container_insights

  db_host              = module.database.address
  db_secret_arn        = module.database.master_user_secret_arn
  db_security_group_id = module.database.security_group_id

  log_retention_days       = var.log_retention_days
  github_sub_prefix        = var.github_sub_prefix
  github_oidc_provider_arn = local.github_oidc_provider_arn
}

module "monitoring" {
  source = "./modules/monitoring"

  name                      = local.name
  alarm_email               = var.alarm_email
  alb_arn_suffix            = module.alb.arn_suffix
  target_group_arn_suffixes = module.alb.target_group_arn_suffixes
  cluster_name              = module.compute.cluster_name
  service_names             = module.compute.service_names
  db_instance_identifier    = module.database.identifier
}
