variable "region" {
  description = "AWS region for everything (Singapore is the closest to Vietnam)."
  type        = string
  default     = "ap-southeast-1"
}

variable "aws_profile" {
  description = "Name of the AWS CLI profile created with `aws configure sso`."
  type        = string
  default     = "blockbet"
}
