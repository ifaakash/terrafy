provider "aws" {
  region = "us-east-1"
}

data "aws_caller_identity" "current" {}
data "aws_region" "current" {}

variable "environment" {
  description = "The environment name (e.g., prod, dev, staging)."
  type        = string
}

variable "vpc_id" {
  description = "The ID of the VPC where the ALB will be deployed."
  type        = string
}

variable "subnet_ids" {
  description = "A list of subnet IDs for the ALB (at least two for high availability)."
  type        = list(string)
}

variable "security_group_ids" {
  description = "A list of security group IDs to associate with the ALB."
  type        = list(string)
}

variable "alb_name_suffix" {
  description = "A suffix for the ALB name. The full name will be `env-alb-suffix`."
  type        = string
  default     = "web"
}

variable "log_bucket_name_suffix" {
  description = "A suffix for the S3 access log bucket name. The full name will be `env-alb-logs-suffix-accountid`."
  type        = string
  default     = "alb"
}

variable "log_prefix" {
  description = "Key prefix for the access logs in the S3 bucket (optional)."
  type        = string
  default     = ""
}

variable "internal_alb" {
  description = "Whether the ALB should be internal or internet-facing."
  type        = bool
  default     = false
}

variable "target_group_name_suffix" {
  description = "A suffix for the ALB target group name. The full name will be `env-tg-suffix`."
  type        = string
  default     = "http"
}

variable "target_group_port" {
  description = "The port on which the targets receive traffic."
  type        = number
  default     = 80
}

variable "listener_port" {
  description = "The port on which the listener listens for requests."
  type        = number
  default     = 80
}

variable "listener_protocol" {
  description = "The protocol for the listener (e.g., HTTP, HTTPS)."
  type        = string
  default     = "HTTP"
}

variable "target_type" {
  description = "The type of target that you must specify when registering targets with this target group. (e.g., ip, instance, lambda)."
  type        = string
  default     = "ip"
}

resource "aws_s3_bucket" "alb_logs" {
  bucket = "${var.environment}-alb-logs-${var.log_bucket_name_suffix}-${data.aws_caller_identity.current.account_id}"

  tags = {
    Environment = var.environment
    Name        = "${var.environment}-alb-logs-${var.log_bucket_name_suffix}"
  }
}

resource "aws_s3_bucket_ownership_controls" "alb_logs_ownership" {
  bucket = aws_s3_bucket.alb_logs.id
  rule {
    object_ownership = "BucketOwnerPreferred"
  }
}

resource "aws_s3_bucket_acl" "alb_logs_acl" {
  depends_on = [aws_s3_bucket_ownership_controls.alb_logs_ownership]
  bucket     = aws_s3_bucket.alb_logs.id
  acl        = "private"
}

resource "aws_s3_bucket_public_access_block" "alb_logs_public_access_block" {
  bucket                  = aws_s3_bucket.alb_logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_policy" "alb_logs_policy" {
  bucket = aws_s3_bucket.alb_logs.id
  policy = jsonencode({
    Version = "2012-10-17",
    Statement = [
      {
        Effect = "Allow",
        Principal = {
          Service = "delivery.logs.amazonaws.com"
        },
        Action = "s3:PutObject",
        Resource = "${aws_s3_bucket.alb_logs.arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*",
        Condition = {
          StringEquals = {
            "s3:x-amz-acl" = "bucket-owner-full-control"
          }
        }
      },
      {
        Effect = "Allow",
        Principal = {
          Service = "delivery.logs.amazonaws.com"
        },
        Action = "s3:GetBucketAcl",
        Resource = aws_s3_bucket.alb_logs.arn
      },
    ]
  })
}

resource "aws_lb" "main" {
  name               = "${var.environment}-alb-${var.alb_name_suffix}"
  internal           = var.internal_alb
  load_balancer_type = "application"
  security_groups    = var.security_group_ids
  subnets            = var.subnet_ids

  access_logs {
    bucket  = aws_s3_bucket.alb_logs.id
    prefix  = var.log_prefix
    enabled = true
  }

  tags = {
    Environment = var.environment
    Name        = "${var.environment}-alb-${var.alb_name_suffix}"
  }
}

resource "aws_lb_target_group" "main" {
  name        = "${var.environment}-tg-${var.target_group_name_suffix}"
  port        = var.target_group_port
  protocol    = "HTTP"
  vpc_id      = var.vpc_id
  target_type = var.target_type

  health_check {
    path                = "/"
    protocol            = "HTTP"
    matcher             = "200"
    interval            = 30
    timeout             = 5
    healthy_threshold   = 3
    unhealthy_threshold = 3
  }

  tags = {
    Environment = var.environment
    Name        = "${var.environment}-tg-${var.target_group_name_suffix}"
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.main.arn
  port              = var.listener_port
  protocol          = var.listener_protocol

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.main.arn
  }

  tags = {
    Environment = var.environment
    Name        = "${var.environment}-listener-${var.listener_port}"
  }
}