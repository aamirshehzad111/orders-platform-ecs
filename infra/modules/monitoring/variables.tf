variable "name" {
  type = string
}

variable "alarm_email" {
  description = "Optional e-mail subscribed to the alert topic (must confirm the subscription)."
  type        = string
  default     = ""
}

variable "alb_arn_suffix" {
  type = string
}

variable "target_group_arn_suffixes" {
  type = map(string)
}

variable "cluster_name" {
  type = string
}

variable "service_names" {
  description = "Map of app name => ECS service name."
  type        = map(string)
}

variable "db_instance_identifier" {
  type = string
}

variable "error_rate_threshold" {
  description = "5xx error-rate alarm threshold in percent."
  type        = number
  default     = 5
}

variable "cpu_threshold" {
  type    = number
  default = 80
}
