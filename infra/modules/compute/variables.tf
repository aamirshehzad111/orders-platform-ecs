variable "name" {
  type = string
}

variable "environment" {
  type = string
}

variable "aws_region" {
  type = string
}

variable "account_id" {
  type = string
}

variable "private_subnet_ids" {
  type = list(string)
}

variable "alb_security_group_id" {
  type = string
}

variable "target_group_arns" {
  description = "Map of app name => ALB target group ARN."
  type        = map(string)
}

variable "ecr_registry" {
  description = "<account>.dkr.ecr.<region>.amazonaws.com"
  type        = string
}

variable "image_tag" {
  description = "Image tag for the first task definition. Later deploys come from the pipeline."
  type        = string
}

variable "ecs_services" {
  type = map(object({
    cpu           = number
    memory        = number
    desired_count = number
  }))
}

variable "container_insights" {
  type = bool
}

variable "db_host" {
  type = string
}

variable "db_secret_arn" {
  type = string
}

variable "db_security_group_id" {
  type = string
}

variable "log_retention_days" {
  type = number
}

variable "github_sub_prefix" {
  description = "OIDC subject prefix GitHub sends for the repo, e.g. repo:OWNER@OWNER_ID/REPO@REPO_ID. Not stored in git: pass with -var or TF_VAR_github_sub_prefix."
  type        = string

  validation {
    condition     = startswith(var.github_sub_prefix, "repo:")
    error_message = "github_sub_prefix must start with repo: (see gh api repos/OWNER/REPO/actions/oidc/customization/sub)."
  }
}

variable "github_oidc_provider_arn" {
  type = string
}

