output "cluster_name" {
  value = module.ecs_cluster.name
}

output "service_names" {
  value = { for k, svc in module.ecs_service : k => svc.name }
}

output "orders_api_security_group_id" {
  value = module.ecs_service["orders-api"].security_group_id
}

output "log_group_names" {
  value = { for k in keys(local.ecs_services) : k => "/ecs/${var.name}/${k}" }
}

output "github_deploy_role_arn" {
  value = aws_iam_role.github_deploy.arn
}
