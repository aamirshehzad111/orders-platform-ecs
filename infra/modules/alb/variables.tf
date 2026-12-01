variable "name" {
  type = string
}

variable "environment" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "public_subnet_ids" {
  type = list(string)
}

variable "domain_name" {
  description = "FQDN served by the ALB, e.g. staging.example.com."
  type        = string
}

variable "route53_zone_id" {
  description = "Route 53 hosted zone that owns domain_name (used for ACM DNS validation and the alias record)."
  type        = string
}

variable "deletion_protection" {
  type = bool
}
