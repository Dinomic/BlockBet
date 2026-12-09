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
