variable "project" {
  type    = string
  default = "orders-platform"
}

variable "environment" {
  description = "staging or production."
  type        = string

  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "environment must be staging or production."
  }
}

variable "aws_region" {
  type    = string
  default = "us-east-1"
}

variable "github_sub_prefix" {
  description = "OIDC subject prefix GitHub sends for the repo, e.g. repo:OWNER@OWNER_ID/REPO@REPO_ID"
  type        = string

  validation {
    condition     = startswith(var.github_sub_prefix, "repo:")
    error_message = "github_sub_prefix must start with repo: (see gh api repos/OWNER/REPO/actions/oidc/customization/sub)."
  }
}

variable "vpc_cidr" {
  type = string
}

variable "azs" {
  type = list(string)
}

variable "public_subnets" {
  type = list(string)
}

variable "private_subnets" {
  type = list(string)
}

variable "database_subnets" {
  type = list(string)
}

variable "single_nat_gateway" {
  type    = bool
  default = true
}

variable "image_tag" {
  description = "Image tag used for the first task definitions. After that, the pipeline deploys new tags."
  type        = string
  default     = "initial"
}

variable "ecs_services" {
  description = "Size of each ECS service. cpu: 256 = 0.25 vCPU, memory in MiB."
  type = map(object({
    cpu           = number
    memory        = number
    desired_count = number
  }))
}

variable "container_insights" {
  description = "Enable ECS Container Insights (extra per-task metrics, extra cost)."
  type        = bool
  default     = false
}

variable "db_instance_class" {
  type    = string
  default = "db.t4g.micro"
}

variable "db_allocated_storage" {
  type    = number
  default = 20
}

variable "db_multi_az" {
  type    = bool
  default = false
}

variable "db_backup_retention_days" {
  type    = number
  default = 7
}

variable "deletion_protection" {
  description = "Protects the ALB and RDS instance from accidental deletion."
  type        = bool
  default     = false
}

variable "domain_name" {
  type = string
}

variable "route53_zone_id" {
  type = string
}

variable "log_retention_days" {
  type    = number
  default = 14
}

variable "alarm_email" {
  type    = string
  default = ""
}

