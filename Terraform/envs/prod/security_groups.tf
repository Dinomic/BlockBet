# Security groups: each layer only accepts traffic from the layer in front of it (see the network artifact).
#   internet -> API Gateway -> vpclink -> alb:80 -> backend:8080 -> rds:5432 and chain:8301
# Rules are separate resources and reference other groups by id, so no group depends on a CIDR of another layer
# and there are no dependency cycles. SSH is not opened anywhere: log in with SSM Session Manager.

resource "aws_security_group" "alb" {
  name        = "blockbet-prod-alb"
  description = "Internal load balancer: HTTP from the API Gateway VPC link only, forwards to the backend"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "blockbet-prod-alb" }

  lifecycle {
    # The description of a security group cannot be edited, so changing the text would replace the group, and the
    # replacement deadlocks: the old group is still referenced by a rule of the backend group. The group created before
    # this text changed keeps its old description; groups created from now on get this one.
    ignore_changes = [description]
  }
}

resource "aws_security_group" "backend" {
  name        = "blockbet-prod-backend"
  description = "Backend EC2: port 8080 from the load balancer only"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "blockbet-prod-backend" }
}

resource "aws_security_group" "chain" {
  name        = "blockbet-prod-chain"
  description = "Chain EC2 (geth): RPC from the backend only"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "blockbet-prod-chain" }
}

resource "aws_security_group" "rds" {
  name        = "blockbet-prod-rds"
  description = "RDS PostgreSQL: port 5432 from the backend only"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "blockbet-prod-rds" }
}

# ---------------------------------------------------------------- load balancer

# The load balancer is internal (no public address): only the API Gateway VPC link can reach it.
# HTTP only: HTTPS on the load balancer needs a domain and a certificate. Clients still use HTTPS to API Gateway,
# and the last hop stays inside the VPC.
resource "aws_security_group" "vpclink" {
  name        = "blockbet-prod-vpclink"
  description = "API Gateway VPC link: sends requests to the internal load balancer"
  vpc_id      = aws_vpc.main.id

  tags = { Name = "blockbet-prod-vpclink" }
}

resource "aws_vpc_security_group_ingress_rule" "alb_from_vpclink" {
  security_group_id            = aws_security_group.alb.id
  description                  = "HTTP from the API Gateway VPC link"
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
  referenced_security_group_id = aws_security_group.vpclink.id
}

resource "aws_vpc_security_group_egress_rule" "vpclink_to_alb" {
  security_group_id            = aws_security_group.vpclink.id
  description                  = "To the load balancer"
  ip_protocol                  = "tcp"
  from_port                    = 80
  to_port                      = 80
  referenced_security_group_id = aws_security_group.alb.id
}

resource "aws_vpc_security_group_egress_rule" "alb_to_backend" {
  security_group_id            = aws_security_group.alb.id
  description                  = "To the backend"
  ip_protocol                  = "tcp"
  from_port                    = var.backend_port
  to_port                      = var.backend_port
  referenced_security_group_id = aws_security_group.backend.id
}

# ---------------------------------------------------------------- backend

resource "aws_vpc_security_group_ingress_rule" "backend_from_alb" {
  security_group_id            = aws_security_group.backend.id
  description                  = "App port from the load balancer"
  ip_protocol                  = "tcp"
  from_port                    = var.backend_port
  to_port                      = var.backend_port
  referenced_security_group_id = aws_security_group.alb.id
}

# Outbound is open: the backend talks to RDS, the chain and, through the NAT, to ECR / SSM / KMS.
resource "aws_vpc_security_group_egress_rule" "backend_all" {
  security_group_id = aws_security_group.backend.id
  description       = "All outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ---------------------------------------------------------------- chain

resource "aws_vpc_security_group_ingress_rule" "chain_from_backend" {
  security_group_id            = aws_security_group.chain.id
  description                  = "JSON-RPC from the backend"
  ip_protocol                  = "tcp"
  from_port                    = var.chain_rpc_port
  to_port                      = var.chain_rpc_port
  referenced_security_group_id = aws_security_group.backend.id
}

# Outbound is open: pulls the geth image, talks to SSM, writes backups to S3 (through the NAT).
resource "aws_vpc_security_group_egress_rule" "chain_all" {
  security_group_id = aws_security_group.chain.id
  description       = "All outbound"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ---------------------------------------------------------------- RDS

# No egress rule: the database never starts a connection.
resource "aws_vpc_security_group_ingress_rule" "rds_from_backend" {
  security_group_id            = aws_security_group.rds.id
  description                  = "PostgreSQL from the backend"
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  referenced_security_group_id = aws_security_group.backend.id
}
