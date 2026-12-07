output "state_bucket" {
  description = "Name of the bucket that holds the Terraform state."
  value       = aws_s3_bucket.tfstate.bucket
}

output "backend_snippet" {
  description = "Paste this into Terraform/envs/prod/backend.tf (a backend block cannot use variables)."
  value       = <<-EOT
    terraform {
      backend "s3" {
        bucket       = "${aws_s3_bucket.tfstate.bucket}"
        key          = "prod/terraform.tfstate"
        region       = "${var.region}"
        profile      = "${var.aws_profile}"
        use_lockfile = true
        encrypt      = true
      }
    }
  EOT
}
