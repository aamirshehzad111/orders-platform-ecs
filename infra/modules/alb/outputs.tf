output "security_group_id" {
  value = module.alb.security_group_id
}

output "dns_name" {
  value = module.alb.dns_name
}

output "arn_suffix" {
  description = "Used as the LoadBalancer dimension in CloudWatch alarms."
  value       = module.alb.arn_suffix
}

output "target_group_arns" {
  value = { for key, tg in module.alb.target_groups : key => tg.arn }
}

output "target_group_arn_suffixes" {
  value = { for key, tg in module.alb.target_groups : key => tg.arn_suffix }
}
