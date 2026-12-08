# KMS key that wraps the AES key encrypting WALLETS.PRIVATE_KEY (property blockbet.wallet-encryption.wrapped-key).
# It lives here, not in envs/prod: if it were destroyed, every wallet key stored in the database (and any backup of it)
# would be unreadable forever.

resource "aws_kms_key" "wallet" {
  description             = "BlockBet: wraps the wallet-encryption AES key"
  enable_key_rotation     = true # yearly rotation; old key versions still decrypt old data
  deletion_window_in_days = 30   # even if destroyed by mistake, it can be cancelled for 30 days

  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_kms_alias" "wallet" {
  name          = "alias/blockbet-wallet"
  target_key_id = aws_kms_key.wallet.key_id
}
