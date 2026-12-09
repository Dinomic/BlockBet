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

resource "aws_apigatewayv2_api" "main" {
  name          = "blockbet-prod"
  protocol_type = "HTTP"
  description   = "BlockBet backend"
}

resource "aws_apigatewayv2_integration" "alb" {
  api_id             = aws_apigatewayv2_api.main.id
  integration_type   = "HTTP_PROXY"
  integration_method = "ANY"
  integration_uri    = aws_lb_listener.http.arn # for a VPC link the target is the listener of the load balancer
  connection_type    = "VPC_LINK"
  connection_id      = aws_apigatewayv2_vpc_link.main.id

  payload_format_version = "1.0" # the only version HTTP_PROXY through a VPC link supports
  timeout_milliseconds   = 30000 # the maximum API Gateway allows; bet writes wait for the chain to mine the transaction
}

# One catch-all route: every path and method goes to the backend, which does its own authentication.
resource "aws_apigatewayv2_route" "default" {
  api_id    = aws_apigatewayv2_api.main.id
  route_key = "$default"
  target    = "integrations/${aws_apigatewayv2_integration.alb.id}"
}

resource "aws_apigatewayv2_stage" "default" {
  api_id      = aws_apigatewayv2_api.main.id
  name        = "$default"
  auto_deploy = true

  # A safety net against a runaway client: requests per second above this get 429 instead of reaching the backend.
  default_route_settings {
    throttling_rate_limit  = 20
    throttling_burst_limit = 50
  }
}
