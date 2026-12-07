# Bootstrap: the S3 bucket that stores the Terraform state of every other stack (envs/prod, ...).
#
# It is a separate stack because the bucket has to exist before any stack can use it as its backend. Its own
# state stays LOCAL (terraform.tfstate in this folder, git-ignored): it only describes this one bucket, and it
# is rarely changed. Run it once; do not delete the bucket afterwards (prevent_destroy is on).

data "aws_caller_identity" "current" {}

locals {
  # Bucket names are global across all AWS accounts, so the account id makes the name unique.
  state_bucket = "blockbet-tfstate-${data.aws_caller_identity.current.account_id}"
}

resource "aws_s3_bucket" "tfstate" {
  bucket = local.state_bucket

  lifecycle {
    prevent_destroy = true # losing this bucket loses track of every resource Terraform created
  }
}

# Every version of the state is kept, so a bad apply or an accidental overwrite can be rolled back.
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

# The state file contains secrets in clear text (database password, keys): encrypt it and never make it public.
resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Refuse any request that is not over HTTPS.
resource "aws_s3_bucket_policy" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        aws_s3_bucket.tfstate.arn,
        "${aws_s3_bucket.tfstate.arn}/*",
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.tfstate]
}
