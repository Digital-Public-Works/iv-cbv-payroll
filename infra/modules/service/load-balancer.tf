#---------------
# Load balancer
#---------------

# ALB for an app running in ECS
#trivy:ignore:aws-0053 Public web application; internet-facing ALB is intentional
resource "aws_lb" "alb" {
  depends_on      = [aws_s3_bucket_policy.access_logs]
  name            = var.service_name
  idle_timeout    = "120"
  internal        = false
  security_groups = [aws_security_group.alb.id]
  subnets         = var.public_subnet_ids

  # Use a separate line to support automated terraform destroy commands
  # checkov:skip=CKV_AWS_150:Allow deletion for automated tests
  enable_deletion_protection = !var.is_temporary

  # checkov:skip=CKV2_AWS_20:Redirect HTTP to HTTPS as part of implementing HTTPS support; tracked in PF-800

  # checkov:skip=CKV2_AWS_28:No WAF in front of the app ALB. see PF-796
  # checkov:skip=CKV2_AWS_76:The only attached WebACL is scale_to_zero's count-only wake ACL, not a protective WAF (see PF-796); the app is Rails, not Java

  # Drop invalid HTTP headers for improved security
  # Note that header names cannot contain underscores
  # https://docs.bridgecrew.io/docs/ensure-that-alb-drops-http-headers
  drop_invalid_header_fields = true

  access_logs {
    bucket  = aws_s3_bucket.access_logs.id
    prefix  = "${var.service_name}-lb"
    enabled = true
  }
}

# Only requests for the app's own host names reach the app; anything else
# (scanners using the bare IP address, the EC2 or load balancer host name) gets
# the listener's fixed 404 instead of tying up a Puma thread for Rails to
# refuse it and counting towards autoscaling. These mirror config.hosts in
# app/config/application.rb, which still has the final say (it only allows one
# subdomain level, for example). Health checks go straight to the task, not
# through these rules.
locals {
  app_domain = var.is_temporary ? aws_lb.alb.dns_name : var.domain_name
  app_host_headers = [
    local.app_domain,
    "*.${local.app_domain}",
    "*.ec2-rdns.amazonaws.com",
  ]
}

# TODO PF-800: redirect HTTP->HTTPS at the ALB. HTTP->HTTPS enforced by Rails config.force_ssl
# See `navapbc/template-infra`'s fix: https://github.com/navapbc/template-infra/commit/f9785a860360d849e6733a26f358f50dfd4d6a80
#trivy:ignore:aws-0054
resource "aws_lb_listener" "alb_listener_http" {
  # checkov:skip=CKV_AWS_2:HTTP->HTTPS enforced by Rails config.force_ssl; see PF-800
  # checkov:skip=CKV_AWS_103:Require TLS 1.2 as part of implementing HTTPS support; tracked in PF-800

  load_balancer_arn = aws_lb.alb.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "app_http_forward" {
  listener_arn = aws_lb_listener.alb_listener_http.arn
  priority     = 100

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app_tg.arn
  }
  condition {
    host_header {
      values = local.app_host_headers
    }
  }
}

resource "aws_lb_listener" "alb_listener_https" {
  count = var.certificate_arn != null ? 1 : 0

  load_balancer_arn = aws_lb.alb.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = var.certificate_arn

  # Use security policy that supports TLS 1.3 but requires at least TLS 1.2
  ssl_policy = "ELBSecurityPolicy-TLS13-1-2-2021-06"

  default_action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }
}

resource "aws_lb_listener_rule" "app_https_forward" {
  count = var.certificate_arn != null ? 1 : 0

  listener_arn = aws_lb_listener.alb_listener_https[0].arn
  priority     = 100

  action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app_tg.arn
  }
  condition {
    host_header {
      values = local.app_host_headers
    }
  }
}

# The partner-config admin API (/api/admin) must never be reachable through the
# public load balancer; only the private, IAM-authenticated API Gateway may
# reach it. These rules run before the /* forward rules (priority 100) on both
# listeners and answer with the same fixed 404 as the listener default.
# Where the gateway exists (modules/admin-api-gateway), its priority-5 rule on
# the HTTPS listener lets the admin path through for traffic from this VPC's
# own addresses only, which is how the gateway's NLB arrives.
# A post-deploy check (bin/check-admin-api-not-public) proves it in every
# environment.
resource "aws_lb_listener_rule" "admin_api_block_http" {
  listener_arn = aws_lb_listener.alb_listener_http.arn
  priority     = 10

  action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }
  condition {
    path_pattern {
      values = ["/api/admin", "/api/admin/*"]
    }
  }
}

resource "aws_lb_listener_rule" "admin_api_block_https" {
  count = var.certificate_arn != null ? 1 : 0

  listener_arn = aws_lb_listener.alb_listener_https[0].arn
  priority     = 10

  action {
    type = "fixed-response"

    fixed_response {
      content_type = "text/plain"
      message_body = "Not Found"
      status_code  = "404"
    }
  }
  condition {
    path_pattern {
      values = ["/api/admin", "/api/admin/*"]
    }
  }
}

resource "aws_lb_target_group" "app_tg" {
  # checkov:skip=CKV_AWS_378:TLS terminates at the ALB; HTTP between ALB and container is within the VPC
  # you must use a prefix, to facilitate successful tg changes
  name_prefix = "app-"
  port        = var.container_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = "ip"
  # allow time for existing processes (namely, generating PDFs) to finish
  deregistration_delay = "120"

  health_check {
    path                = "/health"
    port                = var.container_port
    healthy_threshold   = 2
    unhealthy_threshold = 10
    interval            = 30
    timeout             = 29
    matcher             = "200-299"
  }

  lifecycle {
    create_before_destroy = true
  }
}
