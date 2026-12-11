# The public front door, kept alive across the nightly destroy of envs/prod so the address NEVER changes
# (the mobile app has it built in): https://<id>.execute-api.<region>.amazonaws.com
# An HTTP API costs nothing while nobody calls it. Only the API and its stage live here. The VPC link, the
# integration and the route need the VPC, so envs/prod creates them and attaches them to this API; while prod is
# down the API has no route and answers 404.

resource "aws_apigatewayv2_api" "main" {
  name          = "blockbet-prod" # envs/prod looks the API up by this name
  protocol_type = "HTTP"
  description   = "BlockBet backend"

  lifecycle {
    prevent_destroy = true # a new API means a new address, and every installed app would break
  }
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
