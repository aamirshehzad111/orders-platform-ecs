output "address" {
  value = module.rds.db_instance_address
}

output "identifier" {
  value = module.rds.db_instance_identifier
}

output "master_user_secret_arn" {
  value = module.rds.db_instance_master_user_secret_arn
}

output "security_group_id" {
  value = aws_security_group.db.id
}
