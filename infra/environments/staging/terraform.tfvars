environment = "staging"
aws_region  = "us-east-1"

domain_name     = "staging.orders-platform.com"
route53_zone_id = "Z0000000000000000000"

vpc_cidr           = "10.10.0.0/16"
azs                = ["us-east-1a", "us-east-1b"]
public_subnets     = ["10.10.1.0/24", "10.10.2.0/24"]
private_subnets    = ["10.10.11.0/24", "10.10.12.0/24"]
database_subnets   = ["10.10.21.0/24", "10.10.22.0/24"]
single_nat_gateway = true

# ECS Fargate
ecs_services = {
  orders-api = {
    cpu           = 256
    memory        = 512
    desired_count = 2
  }
  notify-svc = {
    cpu           = 256
    memory        = 512
    desired_count = 2
  }
}

# RDS 
db_instance_class        = "db.t4g.micro"
db_allocated_storage     = 20
db_multi_az              = false
db_backup_retention_days = 7
deletion_protection      = false

# Monitoring
log_retention_days = 14
alarm_email        = ""
