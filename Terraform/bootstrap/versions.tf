terraform {
  # >= 1.10 for the S3 backend's native state locking (use_lockfile): no DynamoDB table needed.
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region  = var.region
  profile = var.aws_profile

  default_tags {
    tags = {
      Project   = "blockbet"
      ManagedBy = "terraform"
      Stack     = "bootstrap"
    }
  }
}
