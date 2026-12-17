# I use a second provider in us-east-1 because CloudFront access-log
# delivery is only configured from that region, even though my site
# bucket is in Frankfurt (eu-central-1).
provider "aws" {
  alias  = "us_east_1"
  region = "us-east-1"
}

# I read my own account ID from AWS instead of writing it in public code.
data "aws_caller_identity" "current" {}

# I keep logs in a separate private bucket, never in my website bucket.
resource "aws_s3_bucket" "logs" {
  bucket = "karimkobe-portfolio-logs-2026"
}

resource "aws_s3_bucket_public_access_block" "logs" {
  bucket                  = aws_s3_bucket.logs.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# I delete logs after 30 days: they contain visitor IP addresses,
# so I keep them only as long as they are useful for security review.
resource "aws_s3_bucket_lifecycle_configuration" "logs" {
  bucket = aws_s3_bucket.logs.id

  rule {
    id     = "expire-cloudfront-logs"
    status = "Enabled"

    filter {
      prefix = "AWSLogs/"
    }

    expiration {
      days = 30
    }
  }
}

# I allow only the AWS log-delivery service to write into my log bucket,
# and only for deliveries from my own account.
resource "aws_s3_bucket_policy" "logs" {
  bucket = aws_s3_bucket.logs.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "AWSLogDeliveryWrite"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = "s3:PutObject"
        Resource  = "${aws_s3_bucket.logs.arn}/AWSLogs/${data.aws_caller_identity.current.account_id}/*"
        Condition = {
          StringEquals = {
            "s3:x-amz-acl"      = "bucket-owner-full-control"
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
          ArnLike = {
            "aws:SourceArn" = "arn:aws:logs:us-east-1:${data.aws_caller_identity.current.account_id}:delivery-source:*"
          }
        }
      },
      {
        Sid       = "AWSLogDeliveryAclCheck"
        Effect    = "Allow"
        Principal = { Service = "delivery.logs.amazonaws.com" }
        Action    = ["s3:GetBucketAcl", "s3:ListBucket"]
        Resource  = aws_s3_bucket.logs.arn
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
          ArnLike = {
            "aws:SourceArn" = "arn:aws:logs:us-east-1:${data.aws_caller_identity.current.account_id}:delivery-source:*"
          }
        }
      }
    ]
  })
}

# Standard logging v2: I wire my distribution (source) to my log
# bucket (destination) through CloudWatch Logs delivery.
resource "aws_cloudwatch_log_delivery_source" "cloudfront" {
  provider     = aws.us_east_1
  name         = "portfolio-cloudfront-access-logs"
  log_type     = "ACCESS_LOGS"
  resource_arn = aws_cloudfront_distribution.site.arn
}

resource "aws_cloudwatch_log_delivery_destination" "logs_s3" {
  provider      = aws.us_east_1
  name          = "portfolio-cloudfront-logs-s3"
  output_format = "json"

  delivery_destination_configuration {
    destination_resource_arn = aws_s3_bucket.logs.arn
  }
}

resource "aws_cloudwatch_log_delivery" "cloudfront" {
  provider                 = aws.us_east_1
  delivery_source_name     = aws_cloudwatch_log_delivery_source.cloudfront.name
  delivery_destination_arn = aws_cloudwatch_log_delivery_destination.logs_s3.arn

  s3_delivery_configuration {
    suffix_path                 = "{yyyy}/{MM}/{dd}/{HH}/"
    enable_hive_compatible_path = false
  }

  depends_on = [aws_s3_bucket_policy.logs]
}

# I add security headers at CloudFront so every response carries them,
# without changing my website files.
resource "aws_cloudfront_response_headers_policy" "site" {
  name = "portfolio-security-headers"

  security_headers_config {
    # I tell browsers to stay on HTTPS. I do not use preload or
    # include-subdomains because I do not own the cloudfront.net domain.
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = false
      preload                    = false
      override                   = true
    }

    # I stop browsers from guessing a different file type than declared.
    content_type_options {
      override = true
    }

    # I do not allow other sites to embed my page in a frame.
    frame_options {
      frame_option = "DENY"
      override     = true
    }

    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = true
    }

    xss_protection {
      mode_block = true
      protection = true
      override   = true
    }

    # My page has inline CSS and no scripts, so I allow only my own
    # styles and block scripts, frames, forms and plugins completely.
    content_security_policy {
      content_security_policy = "default-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; script-src 'none'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'; object-src 'none'"
      override                = true
    }
  }
}