# The public front door: an API Gateway HTTP API with an HTTPS address of its own
# (https://<id>.execute-api.<region>.amazonaws.com), no domain or certificate needed.
#   internet -> HTTP API -> VPC link -> internal load balancer (listener port 80) -> backend
# The VPC link is the private tunnel from API Gateway (outside the VPC) to the internal load balancer.

resource "aws_apigatewayv2_vpc_link" "main" {
  name               = "blockbet-prod"
  security_group_ids = [aws_security_group.vpclink.id]
  subnet_ids         = [for s in aws_subnet.private : s.id]

  tags = { Name = "blockbet-prod" }
}

# The API and its stage belong to the persistent stack (so the address survives destroy); looked up here by name.
data "aws_apigatewayv2_apis" "main" {
  name          = "blockbet-prod"
  protocol_type = "HTTP"
}

locals {
  api_id = one(data.aws_apigatewayv2_apis.main.ids)
}

resource "aws_apigatewayv2_integration" "alb" {
  api_id             = local.api_id
  integration_type   = "HTTP_PROXY"
  integration_method = "ANY"
  integration_uri    = aws_lb_listener.http.arn # for a VPC link the target is the listener of the load balancer
  connection_type    = "VPC_LINK"
  connection_id      = aws_apigatewayv2_vpc_link.main.id

  payload_format_version = "1.0" # the only version HTTP_PROXY through a VPC link supports
  timeout_milliseconds   = 30000 # the maximum API Gateway allows; bet writes wait for the chain to mine the transaction

  lifecycle {
    precondition {
      condition     = local.api_id != null
      error_message = "The API 'blockbet-prod' does not exist. Apply envs/persistent first: it owns the API."
    }
  }
}

# One catch-all route: every path and method goes to the backend, which does its own authentication.
resource "aws_apigatewayv2_route" "default" {
  api_id    = local.api_id
  route_key = "$default"
  target    = "integrations/${aws_apigatewayv2_integration.alb.id}"
}
