output "api_url" {
  description = "Public HTTPS address of the API (use it as API_BASE_URL in the mobile app)."
  value       = "https://${local.api_id}.execute-api.${var.region}.amazonaws.com" # same value as the persistent stack's api_url
}

output "alb_dns_name" {
  description = "DNS name of the internal load balancer (only reachable from inside the VPC)."
  value       = aws_lb.main.dns_name
}

output "backend_instance_ids" {
  description = "Instance id of each backend machine, by availability zone (aws ssm start-session --target <id>)."
  value       = { for az, i in aws_instance.backend : az => i.id }
}

output "chain_instance_id" {
  description = "Instance id of the chain machine (aws ssm start-session --target <id>)."
  value       = aws_instance.chain.id
}

output "chain_rpc_url" {
  description = "JSON-RPC url of node1 for the backend (blockchain.url)."
  value       = "http://${local.chain_ip}:${var.chain_rpc_port}"
}

output "db_endpoint" {
  description = "Host:port of the RDS instance (used by the backend JDBC url)."
  value       = aws_db_instance.main.endpoint
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "public_subnet_ids" {
  value = [for s in aws_subnet.public : s.id]
}

output "private_subnet_ids" {
  value = [for s in aws_subnet.private : s.id]
}
