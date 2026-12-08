# Network of the prod stack: 1 VPC, 2 public + 2 private subnets in 2 availability zones.
#   public  : the load balancer (and the NAT gateway, step 6). Route to the internet through the internet gateway.
#   private : EC2 (chain, backend) and RDS. No public IP. Their route to the internet is added with the NAT (step 6).
# Everything here is free; only the NAT gateway added later costs money per hour.

data "aws_availability_zones" "available" {
  state = "available"

  # Only regular AZs. Without this the list also holds Local Zones (e.g. ap-southeast-1-han-1a, Hanoi),
  # where the load balancer and RDS cannot run.
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, 2)

  public_subnets  = { for i, az in local.azs : az => cidrsubnet(var.vpc_cidr, 8, i) }      # 10.0.0.0/24, 10.0.1.0/24
  private_subnets = { for i, az in local.azs : az => cidrsubnet(var.vpc_cidr, 8, i + 10) } # 10.0.10.0/24, 10.0.11.0/24
}

resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true # RDS and instances get DNS names inside the VPC

  tags = { Name = "blockbet-prod" }
}

resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id

  tags = { Name = "blockbet-prod" }
}

resource "aws_subnet" "public" {
  for_each = local.public_subnets

  vpc_id            = aws_vpc.main.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = { Name = "blockbet-prod-public-${each.key}", Tier = "public" }
}

resource "aws_subnet" "private" {
  for_each = local.private_subnets

  vpc_id            = aws_vpc.main.id
  availability_zone = each.key
  cidr_block        = each.value

  tags = { Name = "blockbet-prod-private-${each.key}", Tier = "private" }
}

resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id

  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.main.id
  }

  tags = { Name = "blockbet-prod-public" }
}

# The 0.0.0.0/0 route to the NAT gateway is added in nat.tf (aws_route.private_nat).
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id

  tags = { Name = "blockbet-prod-private" }
}

resource "aws_route_table_association" "public" {
  for_each = aws_subnet.public

  subnet_id      = each.value.id
  route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "private" {
  for_each = aws_subnet.private

  subnet_id      = each.value.id
  route_table_id = aws_route_table.private.id
}
