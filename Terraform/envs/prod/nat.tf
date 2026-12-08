# NAT gateway: gives the private subnets a way OUT to the internet (ECR, SSM, KMS). Nothing from the internet can
# start a connection into them. This is the first resource of the stack that costs money per hour, so it has a switch:
#   enable_nat = false  ->  the NAT gateway, its Elastic IP and the route are destroyed; the network itself stays.
# One NAT only (in the first public subnet): the backend in the other AZ goes out through it too.

resource "aws_eip" "nat" {
  count  = var.enable_nat ? 1 : 0
  domain = "vpc"

  tags = { Name = "blockbet-prod-nat" }
}

resource "aws_nat_gateway" "main" {
  count         = var.enable_nat ? 1 : 0
  allocation_id = aws_eip.nat[0].id
  subnet_id     = aws_subnet.public[local.azs[0]].id # the NAT must sit in a PUBLIC subnet

  tags = { Name = "blockbet-prod" }

  # The NAT reaches the internet through the internet gateway, which must exist first.
  depends_on = [aws_internet_gateway.main]
}

resource "aws_route" "private_nat" {
  count                  = var.enable_nat ? 1 : 0
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.main[0].id
}
