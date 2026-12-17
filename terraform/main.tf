provider "aws" {
  region = var.aws_region
  default_tags {
    tags = {
      Project     = "devops-assessment"
      Environment = var.environment
      ManagedBy   = "terraform"
    }
  }
}

# Use Default VPC to avoid NAT Gateway costs ($0 Free Tier friendly)
data "aws_vpc" "default" {
  default = true
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

# CloudWatch Log Group with explicit retention
resource "aws_cloudwatch_log_group" "app_logs" {
  name              = "/devops-assessment/${var.environment}/app"
  retention_in_days = var.log_retention_days
}

# Security Group: Expose ONLY application port (no SSH needed — we use AWS SSM!)
resource "aws_security_group" "app_sg" {
  name        = "devops-assessment-${var.environment}-sg"
  description = "Allow HTTP traffic to application port only"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description = "Application HTTP port"
    from_port   = var.app_port
    to_port     = var.app_port
    protocol    = "tcp"
    cidr_blocks = [var.allowed_cidr]
  }

  egress {
    description = "Allow outbound HTTPS for image pulls & CloudWatch"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# Least-Privilege IAM Role & Instance Profile (CloudWatch Logs + SSM Session Manager)
resource "aws_iam_role" "ec2_role" {
  name = "devops-assessment-${var.environment}-ec2-role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "cloudwatch_logs_policy" {
  name = "cloudwatch-logs-least-privilege"
  role = aws_iam_role.ec2_role.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "logs:CreateLogStream",
        "logs:PutLogEvents",
        "logs:DescribeLogStreams"
      ]
      Resource = "${aws_cloudwatch_log_group.app_logs.arn}:*"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm_core" {
  role       = aws_iam_role.ec2_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "ec2_profile" {
  name = "devops-assessment-${var.environment}-profile"
  role = aws_iam_role.ec2_role.name
}

# EC2 Instance
resource "aws_instance" "app_server" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.instance_type
  vpc_security_group_ids = [aws_security_group.app_sg.id]
  iam_instance_profile   = aws_iam_instance_profile.ec2_profile.name

  metadata_options {
    http_tokens = "required" # Enforce IMDSv2
  }

  user_data = templatefile("${path.module}/user_data.sh.tftpl", {
    container_image = var.container_image
    app_port        = var.app_port
    environment     = var.environment
    log_group_name  = aws_cloudwatch_log_group.app_logs.name
    aws_region      = var.aws_region
  })

  tags = {
    Name = "devops-assessment-${var.environment}"
  }
}
