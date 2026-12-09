# RDS PostgreSQL for the backend (database blockbetdb; Flyway creates schema dev and the tables on first start).
# One small instance, no standby, in the same AZ as the chain machine. Private only: no public address, and the
# security group lets in port 5432 from the backend alone.
#
# The master password is NOT in any .tf file and NOT in the state: it lives in the SSM parameter
# /blockbet/prod/db-password (filled from the CLI, see PROGRESS.md). Terraform reads it as an ephemeral value and
# hands it to RDS through the write-only argument password_wo, which is never stored in the state.

ephemeral "aws_ssm_parameter" "db_password" {
  arn             = "arn:aws:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/blockbet/prod/db-password"
  with_decryption = true
}

resource "aws_db_subnet_group" "main" {
  name       = "blockbet-prod"
  subnet_ids = [for s in aws_subnet.private : s.id] # RDS requires subnets in at least 2 AZs, even for one instance

  tags = { Name = "blockbet-prod" }
}

resource "aws_db_instance" "main" {
  identifier = "blockbet-prod"

  engine         = "postgres"
  engine_version = var.db_engine_version
  instance_class = var.db_instance_class

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true # AWS-managed key aws/rds (free)

  # Restoring from a snapshot (the up script passes the newest one): the database name and the master user come from
  # the snapshot, so they are not set here. Without a snapshot the database is created empty and Flyway fills it.
  snapshot_identifier        = var.db_snapshot_id == "" ? null : var.db_snapshot_id
  db_name                    = var.db_snapshot_id == "" ? "blockbetdb" : null
  username                   = var.db_snapshot_id == "" ? "blockbet" : null
  password_wo                = ephemeral.aws_ssm_parameter.db_password.value
  password_wo_version        = 1 # bump it to push a new password to RDS
  db_subnet_group_name       = aws_db_subnet_group.main.name
  vpc_security_group_ids     = [aws_security_group.rds.id]
  availability_zone          = local.azs[0] # same AZ as the chain machine
  multi_az                   = false
  publicly_accessible        = false
  backup_retention_period    = 0 # research environment: the data is rebuilt together with the chain, no automated backups
  skip_final_snapshot        = true
  deletion_protection        = false
  auto_minor_version_upgrade = true
  apply_immediately          = true

  tags = { Name = "blockbet-prod" }

  lifecycle {
    # These only matter when the instance is created. Without this, a later run without the snapshot variable would
    # see a difference and replace (destroy and recreate) a running database.
    ignore_changes = [snapshot_identifier, db_name, username]
  }
}
