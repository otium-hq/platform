# The F-Droid repo's delivery (otium ADR §26): a private bucket the tower uploads to, and CloudFront in front of it
# as fdroid.otium.run. DNS is at Namecheap, so its records are set there, not here.
terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = { source = "hashicorp/aws", version = "~> 6.75" }
  }
  backend "s3" {
    bucket       = "otium-tofu-state"
    key          = "delivery.tfstate"
    region       = "us-east-1"
    use_lockfile = true
  }
}

locals {
  host = "fdroid.otium.run"
}

provider "aws" {
  region = "us-east-1" # CloudFront only takes certificates from here
  # Reason: the account also holds other projects; a wrong credential stops here instead of building elsewhere
  allowed_account_ids = ["878287304298"]
}

resource "aws_s3_bucket" "fdroid" {
  bucket = "otium-fdroid"
}

resource "aws_s3_bucket_public_access_block" "fdroid" {
  bucket                  = aws_s3_bucket.fdroid.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

data "aws_iam_policy_document" "cloudfront_reads" {
  statement {
    # Reason: without ListBucket, S3 answers 403 for a missing file, where phones expect 404
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.fdroid.arn, "${aws_s3_bucket.fdroid.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.fdroid.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "fdroid" {
  bucket = aws_s3_bucket.fdroid.id
  policy = data.aws_iam_policy_document.cloudfront_reads.json
}

resource "aws_acm_certificate" "fdroid" {
  domain_name       = local.host
  validation_method = "DNS"
}

# Waits until the validation record is live at Namecheap
resource "aws_acm_certificate_validation" "fdroid" {
  certificate_arn = aws_acm_certificate.fdroid.arn
}

resource "aws_cloudfront_origin_access_control" "fdroid" {
  name                              = "otium-fdroid"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

resource "aws_cloudfront_distribution" "fdroid" {
  comment         = "OTIUM's F-Droid repo"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100"
  aliases         = [local.host]
  # Reason: / would otherwise answer with S3's listing of the bucket
  default_root_object = "repo/index.html"

  origin {
    origin_id                = "s3"
    domain_name              = aws_s3_bucket.fdroid.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.fdroid.id
  }
  default_cache_behavior {
    target_origin_id       = "s3"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    # Reason: CI reuses APK names, so a cached APK could miss the hash in a newer index and phones would refuse it
    cache_policy_id = data.aws_cloudfront_cache_policy.disabled.id
  }
  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.fdroid.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

# The tower's publisher. Its access key is made by hand (readme.md): one made here would sit in the state file.
resource "aws_iam_user" "publisher" {
  name = "otium-fdroid-publisher"
}

data "aws_iam_policy_document" "publisher" {
  statement {
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.fdroid.arn]
  }
  statement {
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.fdroid.arn}/repo/*"]
  }
}

resource "aws_iam_user_policy" "publisher" {
  name   = "publish"
  user   = aws_iam_user.publisher.name
  policy = data.aws_iam_policy_document.publisher.json
}

output "edge" {
  value = aws_cloudfront_distribution.fdroid.domain_name
}

output "validation_record" {
  value = one(aws_acm_certificate.fdroid.domain_validation_options)
}
