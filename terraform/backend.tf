terraform {
  required_version = ">= 1.10.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.80"
    }
  }

  # S3 Remote State with Native State Locking (Terraform 1.10+ use_lockfile = true)
  # Replace bucket name with your globally unique S3 bucket before `terraform init`
  backend "s3" {
    bucket       = "CHANGE-ME-devops-assessment-tfstate"
    key          = "devops-assessment/terraform.tfstate"
    region       = "us-east-1"
    encrypt      = true
    use_lockfile = true
  }
}
