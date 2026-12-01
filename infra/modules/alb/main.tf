module "acm" {
  source  = "terraform-aws-modules/acm/aws"
  version = "~> 5.2"

  domain_name         = var.domain_name
  zone_id             = var.route53_zone_id
  validation_method   = "DNS"
  wait_for_validation = true
}

module "alb" {
  source  = "terraform-aws-modules/alb/aws"
  version = "~> 9.13"

  name    = var.name
  vpc_id  = var.vpc_id
  subnets = var.public_subnet_ids

  enable_deletion_protection = var.deletion_protection
  drop_invalid_header_fields = true

  security_group_ingress_rules = {
    http = {
      from_port   = 80
      to_port     = 80
      ip_protocol = "tcp"
      cidr_ipv4   = "0.0.0.0/0"
      description = "HTTP (redirected to HTTPS)"
    }
    https = {
      from_port   = 443
      to_port     = 443
      ip_protocol = "tcp"
      cidr_ipv4   = "0.0.0.0/0"
      description = "HTTPS"
    }
  }
  security_group_egress_rules = {
    to_orders_api = {
      from_port   = 8000
      to_port     = 8000
      ip_protocol = "tcp"
      cidr_ipv4   = var.vpc_cidr
      description = "To orders-api tasks in the VPC"
    }
    to_notify_svc = {
      from_port   = 3000
      to_port     = 3000
      ip_protocol = "tcp"
      cidr_ipv4   = var.vpc_cidr
      description = "To notify-svc tasks in the VPC"
    }
  }

  listeners = {
    http-redirect = {
      port     = 80
      protocol = "HTTP"
      redirect = {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }

    https = {
      port            = 443
      protocol        = "HTTPS"
      ssl_policy      = "ELBSecurityPolicy-TLS13-1-2-2021-06"
      certificate_arn = module.acm.acm_certificate_arn

      fixed_response = {
        content_type = "application/json"
        message_body = "{\"error\":\"not found\"}"
        status_code  = "404"
      }

      rules = {
        orders = {
          priority = 10
          actions  = [{ type = "forward", target_group_key = "orders-api" }]
          conditions = [{
            path_pattern = { values = ["/orders", "/orders/*"] }
          }]
        }
        notify = {
          priority = 20
          actions  = [{ type = "forward", target_group_key = "notify-svc" }]
          conditions = [{
            path_pattern = { values = ["/notify", "/notify/*"] }
          }]
        }
      }
    }
  }

  target_groups = {
    orders-api = {
      name                 = "${var.environment}-orders-api"
      protocol             = "HTTP"
      port                 = 8000
      target_type          = "ip"  # Fargate tasks register by IP
      create_attachment    = false # the ECS service registers its tasks
      deregistration_delay = 30
      health_check = {
        enabled             = true
        path                = "/health"
        port                = "traffic-port"
        protocol            = "HTTP"
        matcher             = "200"
        interval            = 15
        timeout             = 5
        healthy_threshold   = 2
        unhealthy_threshold = 3
      }
    }

    notify-svc = {
      name                 = "${var.environment}-notify-svc"
      protocol             = "HTTP"
      port                 = 3000
      target_type          = "ip" # Fargate tasks register by IP
      create_attachment    = false
      deregistration_delay = 30
      health_check = {
        enabled             = true
        path                = "/health"
        port                = "traffic-port"
        protocol            = "HTTP"
        matcher             = "200"
        interval            = 15
        timeout             = 5
        healthy_threshold   = 2
        unhealthy_threshold = 3
      }
    }
  }
}

resource "aws_route53_record" "app" {
  zone_id = var.route53_zone_id
  name    = var.domain_name
  type    = "A"

  alias {
    name                   = module.alb.dns_name
    zone_id                = module.alb.zone_id
    evaluate_target_health = true
  }
}
