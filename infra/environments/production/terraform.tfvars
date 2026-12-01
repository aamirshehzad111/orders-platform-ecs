environment = "production"
aws_region  = "us-east-1"

domain_name     = "app.orders-platform.com"
route53_zone_id = "Z0000000000000000000"

# Networking 
vpc_cidr           = "10.20.0.0/16"
azs                = ["us-east-1a", "us-east-1b"]
public_subnets     = ["10.20.1.0/24", "10.20.2.0/24"]
private_subnets    = ["10.20.11.0/24", "10.20.12.0/24"]
database_subnets   = ["10.20.21.0/24", "10.20.22.0/24"]
single_nat_gateway = false

# ECS Fargate
ecs_services = {
  orders-api = {
    cpu           = 512
    memory        = 1024
    desired_count = 3
  }
  notify-svc = {
    cpu           = 256
    memory        = 512
    desired_count = 3
  }
}

# RDS 
db_instance_class        = "db.t4g.small"
db_allocated_storage     = 50
db_multi_az              = true
db_backup_retention_days = 14
deletion_protection      = true

# Monitoring
log_retention_days = 30
alarm_email        = ""
