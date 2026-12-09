# IAM roles for the EC2 instances. An instance gets temporary credentials from its role, so no access key is ever
# stored on the machine. Least privilege: the backend can read the secrets and use the wallet KMS key; the chain
# machine can only read/write its backup prefix in the artifacts bucket.

data "aws_caller_identity" "current" {}

# Things created by the persistent stack (looked up, not managed here).
data "aws_kms_alias" "wallet" {
  name = "alias/blockbet-wallet"
}

data "aws_ecr_repository" "backend" {
  name = "blockbet-backend"
}

data "aws_s3_bucket" "artifacts" {
  bucket = "blockbet-artifacts-${data.aws_caller_identity.current.account_id}"
}

data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]

    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

# ---------------------------------------------------------------- backend

resource "aws_iam_role" "backend" {
  name               = "blockbet-prod-backend"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

# Lets the instance register with Systems Manager, so you can open a shell from the console (no SSH).
resource "aws_iam_role_policy_attachment" "backend_ssm_core" {
  role       = aws_iam_role.backend.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "backend" {
  # Read the secrets at startup. The SecureString values use the AWS-managed key alias/aws/ssm, which needs no extra grant.
  statement {
    sid       = "ReadSecrets"
    actions   = ["ssm:GetParameter", "ssm:GetParameters", "ssm:GetParametersByPath"]
    resources = ["arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/blockbet/prod/*"]
  }

  # The backend unwraps the wallet AES key with this key at startup (WalletKeyCipher).
  statement {
    sid       = "UnwrapWalletKey"
    actions   = ["kms:Decrypt"]
    resources = [data.aws_kms_alias.wallet.target_key_arn]
  }

  # Pull the backend image.
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"] # this action does not support resource-level permissions
  }

  statement {
    sid = "EcrPull"
    actions = [
      "ecr:BatchGetImage",
      "ecr:GetDownloadUrlForLayer",
      "ecr:BatchCheckLayerAvailability",
    ]
    resources = [data.aws_ecr_repository.backend.arn]
  }
}

resource "aws_iam_role_policy" "backend" {
  name   = "backend-access"
  role   = aws_iam_role.backend.id
  policy = data.aws_iam_policy_document.backend.json
}

resource "aws_iam_instance_profile" "backend" {
  name = "blockbet-prod-backend"
  role = aws_iam_role.backend.name
}

# ---------------------------------------------------------------- chain

resource "aws_iam_role" "chain" {
  name               = "blockbet-prod-chain"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role_policy_attachment" "chain_ssm_core" {
  role       = aws_iam_role.chain.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

data "aws_iam_policy_document" "chain" {
  # Back up and restore the chain data under chain/ in the artifacts bucket.
  statement {
    sid       = "ListArtifactsBucket"
    actions   = ["s3:ListBucket"]
    resources = [data.aws_s3_bucket.artifacts.arn]

    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = ["chain/*"]
    }
  }

  statement {
    sid       = "ChainBackupObjects"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload"] # the backup is streamed, so it is a multipart upload
    resources = ["${data.aws_s3_bucket.artifacts.arn}/chain/*"]
  }
}

resource "aws_iam_role_policy" "chain" {
  name   = "chain-backup"
  role   = aws_iam_role.chain.id
  policy = data.aws_iam_policy_document.chain.json
}

resource "aws_iam_instance_profile" "chain" {
  name = "blockbet-prod-chain"
  role = aws_iam_role.chain.name
}
