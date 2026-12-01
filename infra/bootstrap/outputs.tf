output "state_bucket" {
  description = "S3 bucket for Terraform remote state"
  value       = module.state_bucket.s3_bucket_id
}

output "github_oidc_provider_arn" {
  value = data.aws_iam_openid_connect_provider.github.arn
}

output "terraform_plan_role_arn" {
  description = "Set as GitHub repository variable TF_PLAN_ROLE_ARN."
  value       = aws_iam_role.terraform_plan.arn
}

output "ecr_push_role_arn" {
  description = "Set as GitHub repository variable ECR_PUSH_ROLE_ARN."
  value       = aws_iam_role.ecr_push.arn
}

output "ecr_registry" {
  description = "Set as GitHub repository variable ECR_REGISTRY."
  value       = "${local.account_id}.dkr.ecr.${var.aws_region}.amazonaws.com"
}

output "ecr_repository_urls" {
  value = { for app, repo in module.ecr : app => repo.repository_url }
}
