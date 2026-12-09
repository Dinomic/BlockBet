# The backend: one EC2 in each availability zone (private subnets), running the Docker image from ECR.
# First boot (user data, runs once): install Docker, log in to ECR with the instance role, read the secrets from SSM
# Parameter Store into an env-file that only root can read, and start the container with that env-file.
# Spring Boot picks the values up through its relaxed binding (SPRING_DATASOURCE_URL, SECURITY_JWT_SECRETKEY, ...),
# so no secret is written in this repository or in the Terraform state.
#
# No SSH and no public address: open a shell with SSM Session Manager. Log: /var/log/backend-setup.log
# The load balancer in front of these machines is added in the next step.

locals {
  ecr_registry = split("/", data.aws_ecr_repository.backend.repository_url)[0]
}

resource "aws_instance" "backend" {
  for_each = toset(local.azs)

  ami                    = data.aws_ami.al2023.id
  instance_type          = var.backend_instance_type
  subnet_id              = aws_subnet.private[each.key].id
  vpc_security_group_ids = [aws_security_group.backend.id]
  iam_instance_profile   = aws_iam_instance_profile.backend.name

  user_data = replace(templatefile("${path.module}/backend_userdata.sh.tftpl", {
    region   = var.region
    registry = local.ecr_registry
    image    = "${data.aws_ecr_repository.backend.repository_url}:${var.backend_image_tag}"
    db_host  = aws_db_instance.main.address
    chain    = "http://${local.chain_ip}:${var.chain_rpc_port}"
  }), "\r\n", "\n")
  user_data_replace_on_change = true

  metadata_options {
    http_endpoint = "enabled"
    http_tokens   = "required" # IMDSv2 only
    # 2, not 1: the app runs inside a container (one more network hop). With 1 the container cannot reach the instance
    # metadata service, so the AWS SDK finds no credentials and the KMS call that unwraps the wallet key fails.
    http_put_response_hop_limit = 2
  }

  root_block_device {
    volume_size = 16
    volume_type = "gp3"
    encrypted   = true
  }

  tags = { Name = "blockbet-prod-backend-${each.key}" }

  # The database and the chain must exist (the app deploys the contracts and migrates the schema at startup),
  # and the way out to the internet (ECR, SSM, Docker packages) must be open.
  depends_on = [
    aws_route.private_nat,
    aws_db_instance.main,
    aws_instance.chain,
  ]

  lifecycle {
    ignore_changes = [ami] # a newer Amazon Linux image must not replace a running machine

    precondition {
      condition     = var.enable_nat
      error_message = "The backend machines pull Docker and the image at first boot and need the NAT gateway: add -var=\"enable_nat=true\"."
    }
  }
}
