# The chain machine: one EC2 in the private subnet of the first AZ that runs the existing docker-compose
# (bootnode + 2 Clique signers + netstats). The backend reaches node1 on <private ip>:8301.
#
#   - Fixed private IP, so the backend can use a URL that never changes.
#   - Chain data lives on a separate EBS volume mounted at /data/chain (DATA_DIR of the compose file), not on the root disk.
#   - The compose files are uploaded to the artifacts bucket (chain/config/) and downloaded by the machine at first boot.
#   - It needs the NAT: first boot installs Docker, downloads docker compose, pulls the geth image and builds netstats.
#   - No SSH and no public address: open a shell with SSM Session Manager.
#
# First boot runs the user data once. Check it from a Session Manager shell: sudo cat /var/log/chain-setup.log

locals {
  chain_ip   = cidrhost(aws_subnet.private[local.azs[0]].cidr_block, 10) # 10.0.10.10
  chain_conf = "${path.module}/../../../Blockchain"
}

data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-kernel-*-x86_64"] # Amazon Linux 2023, x86_64 (the geth image is x86_64)
  }
}

# ---------------------------------------------------------------- compose files in S3

# Line endings are forced to LF: a CRLF checkout on Windows would break the shell script inside the compose file.
resource "aws_s3_object" "chain_compose" {
  bucket  = data.aws_s3_bucket.artifacts.id
  key     = "chain/config/docker-compose.yml"
  content = replace(file("${local.chain_conf}/docker-compose.yml"), "\r\n", "\n")
}

resource "aws_s3_object" "chain_genesis" {
  bucket  = data.aws_s3_bucket.artifacts.id
  key     = "chain/config/genesis.json"
  content = replace(file("${local.chain_conf}/genesis.json"), "\r\n", "\n")
}

resource "aws_s3_object" "chain_netstats_dockerfile" {
  bucket  = data.aws_s3_bucket.artifacts.id
  key     = "chain/config/netstats/Dockerfile"
  content = replace(file("${local.chain_conf}/netstats/Dockerfile"), "\r\n", "\n")
}

# ---------------------------------------------------------------- data volume

resource "aws_ebs_volume" "chain" {
  availability_zone = local.azs[0] # a volume lives in one AZ, so the chain machine stays in that AZ
  size              = var.chain_volume_size
  type              = "gp3"
  encrypted         = true # AWS-managed key aws/ebs (free)

  tags = { Name = "blockbet-prod-chain-data" }
}

resource "aws_volume_attachment" "chain" {
  device_name = "/dev/sdf"
  volume_id   = aws_ebs_volume.chain.id
  instance_id = aws_instance.chain.id

  # On destroy, stop the machine first so the detach does not hang on a mounted volume.
  stop_instance_before_detaching = true
}

# ---------------------------------------------------------------- the machine

resource "aws_instance" "chain" {
  ami                    = data.aws_ami.al2023.id
  instance_type          = var.chain_instance_type
  subnet_id              = aws_subnet.private[local.azs[0]].id
  private_ip             = local.chain_ip
  vpc_security_group_ids = [aws_security_group.chain.id]
  iam_instance_profile   = aws_iam_instance_profile.chain.name

  user_data = replace(templatefile("${path.module}/chain_userdata.sh.tftpl", {
    region    = var.region
    bucket    = data.aws_s3_bucket.artifacts.id
    volume_id = replace(aws_ebs_volume.chain.id, "-", "") # how the volume shows up under /dev/disk/by-id
  }), "\r\n", "\n")
  user_data_replace_on_change = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size = 16
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "blockbet-prod-chain" }

  # The files must be in S3 and the way out to the internet must exist before the first boot needs them.
  depends_on = [
    aws_route.private_nat,
    aws_s3_object.chain_compose,
    aws_s3_object.chain_genesis,
    aws_s3_object.chain_netstats_dockerfile,
  ]

  lifecycle {
    # A newer Amazon Linux image must not replace a running chain machine.
    ignore_changes = [ami]

    precondition {
      condition     = var.enable_nat
      error_message = "The chain machine downloads Docker and images at first boot and needs the NAT gateway: add -var=\"enable_nat=true\"."
    }
  }
}
