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

variable "enable_nat" {
  description = "Create the NAT gateway (billed per hour). false removes it and the private subnets lose their way out to the internet."
  type        = bool
  default     = false # off by default so nothing bills per hour by accident; turn on with -var="enable_nat=true"
}

variable "backend_port" {
  description = "Port the Spring Boot backend listens on."
  type        = number
  default     = 8080
}

variable "chain_rpc_port" {
  description = "Port of the geth node JSON-RPC that the backend calls (node1 is published on 8301 by the compose file)."
  type        = number
  default     = 8301
}

variable "db_instance_class" {
  description = "RDS instance size. db.t4g.micro is the smallest and is in the free plan list."
  type        = string
  default     = "db.t4g.micro"
}

variable "db_engine_version" {
  description = "PostgreSQL major version; AWS picks the latest minor."
  type        = string
  default     = "17"
}

variable "aws_profile" {
  description = "Name of the AWS CLI profile created with `aws configure sso`."
  type        = string
  default     = "blockbet"
}
