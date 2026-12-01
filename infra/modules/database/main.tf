# The only ingress rule (3306 from the orders-api tasks' security group) is added in
# the compute module, because that security group is created there.
resource "aws_security_group" "db" {
  name        = "${var.name}-mysql"
  description = "MySQL - only reachable from the orders-api ECS tasks"
  vpc_id      = var.vpc_id
}

module "rds" {
  source  = "terraform-aws-modules/rds/aws"
  version = "~> 6.10"

  identifier = var.name

  engine               = "mysql"
  engine_version       = "8.4"
  family               = "mysql8.4"
  major_engine_version = "8.4"
  instance_class       = var.instance_class

  allocated_storage     = var.allocated_storage
  max_allocated_storage = var.allocated_storage * 2
  storage_type          = "gp3"
  storage_encrypted     = true

  db_name  = "orders"
  username = "orders_admin"
  port     = 3306

  manage_master_user_password = true

  multi_az               = var.multi_az
  db_subnet_group_name   = var.db_subnet_group_name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false

  backup_retention_period = var.backup_retention_days
  backup_window           = "03:00-04:00"
  maintenance_window      = "Mon:04:30-Mon:05:30"
  copy_tags_to_snapshot   = true

  deletion_protection                    = var.deletion_protection
  skip_final_snapshot                    = !var.deletion_protection
  apply_immediately                      = !var.deletion_protection
  create_db_option_group                 = false
  create_monitoring_role                 = false
  monitoring_interval                    = 0
  enabled_cloudwatch_logs_exports        = ["error", "slowquery"]
  create_cloudwatch_log_group            = true
  cloudwatch_log_group_retention_in_days = var.log_retention_days
}
