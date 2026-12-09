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

variable "chain_instance_type" {
  description = "Size of the chain machine (3 geth containers + netstats need about 2 GiB). x86_64 only: the geth image is x86_64."
  type        = string
  default     = "t3.small"
}

variable "db_snapshot_id" {
  description = "RDS snapshot to restore the database from. Empty creates an empty database. The up script fills it with the newest snapshot saved by the down script."
  type        = string
  default     = ""
}

variable "backend_instance_type" {
  description = "Size of each backend machine (Spring Boot with JVM heap at 75% of the container memory)."
  type        = string
  default     = "t3.small"
}

variable "backend_image_tag" {
  description = "Tag of the backend image in ECR that the machines pull at first boot."
  type        = string
  default     = "latest"
}

variable "chain_volume_size" {
  description = "Size in GiB of the EBS volume that holds the chain data."
  type        = number
  default     = 20
}

variable "aws_profile" {
  description = "Name of the AWS CLI profile created with `aws configure sso`."
  type        = string
  default     = "blockbet"
}
