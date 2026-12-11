output "ecr_repository_url" {
  description = "Where to `docker push` the backend image."
  value       = aws_ecr_repository.backend.repository_url
}

output "wallet_kms_key_arn" {
  description = "KMS key that wraps the wallet-encryption AES key."
  value       = aws_kms_key.wallet.arn
}

output "secret_parameter_names" {
  description = "SSM parameters to fill in from the CLI (they hold CHANGE_ME until then)."
  value       = [for p in aws_ssm_parameter.secret : p.name]
}

output "api_url" {
  description = "Permanent public HTTPS address of the API (use it as API_BASE_URL when building the mobile app)."
  value       = aws_apigatewayv2_stage.default.invoke_url
}

output "artifacts_bucket" {
  description = "Bucket for the chain backup."
  value       = aws_s3_bucket.artifacts.bucket
}
