variable "aws_region" {
  description = "AWS region for shared resources."
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "Project name used as a prefix for all resources."
  type        = string
  default     = "orders-platform"
}

variable "github_sub_prefix" {
  description = "OIDC subject prefix GitHub sends for the repo, e.g. repo:OWNER@OWNER_ID/REPO@REPO_ID. Not stored in git: pass with -var or TF_VAR_github_sub_prefix."
  type        = string

  validation {
    condition     = startswith(var.github_sub_prefix, "repo:")
    error_message = "github_sub_prefix must start with repo: (see gh api repos/OWNER/REPO/actions/oidc/customization/sub)."
  }
}

variable "apps" {
  description = "Applications that get an ECR repository."
  type        = list(string)
  default     = ["orders-api", "notify-svc"]
}

