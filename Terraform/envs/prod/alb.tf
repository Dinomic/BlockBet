# Internal Application Load Balancer in front of the two backend machines.
#   - "internal": no public address, it lives in the private subnets. Only the API Gateway VPC link (next step) reaches it.
#   - It spreads requests over the two backends and takes a backend out of rotation while /actuator/health is not 200.
#   - HTTP on port 80: HTTPS here would need a domain and a certificate. Clients use HTTPS to API Gateway.

resource "aws_lb" "main" {
  name               = "blockbet-prod"
  load_balancer_type = "application"
  internal           = true
  security_groups    = [aws_security_group.alb.id]
  subnets            = [for s in aws_subnet.private : s.id] # a load balancer needs subnets in 2 AZs

  enable_deletion_protection = false # the prod stack is destroyed on purpose

  tags = { Name = "blockbet-prod" }
}

resource "aws_lb_target_group" "backend" {
  name        = "blockbet-prod-backend"
  vpc_id      = aws_vpc.main.id
  target_type = "instance"
  protocol    = "HTTP"
  port        = var.backend_port

  # Faster than the 300 s default so a destroy or a redeploy does not wait for connections to drain.
  deregistration_delay = 30

  health_check {
    path                = "/actuator/health"
    matcher             = "200"
    interval            = 15
    timeout             = 5
    healthy_threshold   = 2 # 2 good checks in a row: in rotation
    unhealthy_threshold = 3 # 3 bad checks in a row: out of rotation
  }

  tags = { Name = "blockbet-prod-backend" }
}

resource "aws_lb_target_group_attachment" "backend" {
  for_each = aws_instance.backend

  target_group_arn = aws_lb_target_group.backend.arn
  target_id        = each.value.id
  port             = var.backend_port
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.backend.arn
  }
}
