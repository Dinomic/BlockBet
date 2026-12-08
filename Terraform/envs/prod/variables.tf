variable "region" {
  description = "AWS region for everything (Singapore is the closest to Vietnam)."
  type        = string
  default     = "ap-southeast-1"
}

variable "vpc_cidr" {
  description = "CIDR block of the prod VPC."
  type        = string
  default     = "10.0.0.0/16"
}

variable "aws_profile" {
  description = "Name of the AWS CLI profile created with `aws configure sso`."
  type        = string
  default     = "blockbet"
}
