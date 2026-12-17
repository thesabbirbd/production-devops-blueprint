variable "aws_region" {
  description = "AWS region to deploy resources"
  type        = string
  default     = "us-east-1"
}

variable "environment" {
  description = "Deployment environment (staging or production)"
  type        = string
  validation {
    condition     = contains(["staging", "production"], var.environment)
    error_message = "Environment must be either staging or production."
  }
}

variable "instance_type" {
  description = "EC2 instance type (Free Tier eligible: t2.micro or t3.micro)"
  type        = string
  default     = "t3.micro"
}

variable "container_image" {
  description = "Full container image URI (e.g., ghcr.io/user/repo:v1.0.0)"
  type        = string
}

variable "app_port" {
  description = "Application port exposed on EC2"
  type        = number
  default     = 8080
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention period in days"
  type        = number
  default     = 14
}

variable "allowed_cidr" {
  description = "CIDR block allowed to access the application port"
  type        = string
  default     = "0.0.0.0/0"
}
