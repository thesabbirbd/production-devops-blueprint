output "instance_id" {
  description = "EC2 Instance ID (used by GitHub Actions SSM deploy)"
  value       = aws_instance.app_server.id
}

output "public_ip" {
  description = "Public IP address of the EC2 instance"
  value       = aws_instance.app_server.public_ip
}

output "app_url" {
  description = "Application URL"
  value       = "http://${aws_instance.app_server.public_ip}:${var.app_port}"
}

output "cloudwatch_log_group" {
  description = "CloudWatch Log Group name"
  value       = aws_cloudwatch_log_group.app_logs.name
}
