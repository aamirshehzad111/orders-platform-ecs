variable "name" {
  type = string
}

variable "vpc_cidr" {
  type = string
}

variable "azs" {
  description = "At least two availability zones."
  type        = list(string)

  validation {
    condition     = length(var.azs) >= 2
    error_message = "Use at least two availability zones."
  }
}

variable "public_subnets" {
  description = "One CIDR per AZ, for the ALB and NAT gateways."
  type        = list(string)
}

variable "private_subnets" {
  description = "One CIDR per AZ, for the ECS tasks."
  type        = list(string)
}

variable "database_subnets" {
  description = "One CIDR per AZ, for RDS."
  type        = list(string)
}

variable "single_nat_gateway" {
  description = "true = one shared NAT gateway (cheaper), false = one per AZ (highly available)."
  type        = bool
}
