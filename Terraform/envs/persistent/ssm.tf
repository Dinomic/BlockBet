# Secrets the backend reads at startup (the EC2 instance role gets ssm:GetParameter on /blockbet/prod/* later).
#
# Terraform only creates the EMPTY slots. The real values are never written in a .tf file, because every value
# Terraform manages ends up in the state file in clear text. Fill each one from the CLI, see outputs.tf / PROGRESS.md:
#   aws ssm put-parameter --name /blockbet/prod/jwt-secret-key --type SecureString --overwrite --value "..." --profile blockbet
# ignore_changes = [value] stops Terraform from resetting a value you set that way.
# SecureString uses the AWS-managed key alias/aws/ssm (free), not the wallet key.

locals {
  secret_parameters = {
    jwt-secret-key           = "JWT signing key (security.jwt.secretKey)"
    main-account-private-key = "Private key of blockchain.mainAccount, the faucet and contract owner"
    wallet-wrapped-key       = "Base64 AES key encrypted with the wallet KMS key (blockbet.wallet-encryption.wrapped-key)"
    db-password              = "Master password of the RDS PostgreSQL (read by the prod stack when it creates the database, and by the backend)"
  }
}

resource "aws_ssm_parameter" "secret" {
  for_each = local.secret_parameters

  name        = "/blockbet/prod/${each.key}"
  description = each.value
  type        = "SecureString"
  value       = "CHANGE_ME" # placeholder, replaced from the CLI

  lifecycle {
    ignore_changes  = [value]
    prevent_destroy = true
  }
}
