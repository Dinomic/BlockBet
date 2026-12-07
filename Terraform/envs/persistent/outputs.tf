output "ecr_repository_url" {
  description = "Where to `docker push` the backend image."
  value       = aws_ecr_repository.backend.repository_url
}

output "artifacts_bucket" {
  description = "Bucket for the chain backup."
  value       = aws_s3_bucket.artifacts.bucket
}
