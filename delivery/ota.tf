# Phone updates (otium ADR §26): a private bucket publish_ota.py uploads to, and CloudFront in front of it as
# ota.otium.run, where Lineage's Updater asks for /api/v2/devices/<device>/builds. A copy of main.tf's store, so the
# store's live state stays as it is. DNS is at Namecheap, so its records are set there, not here.
locals {
  ota_host = "ota.otium.run"
}

resource "aws_s3_bucket" "ota" {
  bucket = "otium-ota"
}

resource "aws_s3_bucket_public_access_block" "ota" {
  bucket                  = aws_s3_bucket.ota.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# Reason: an upload cut short leaves its parts in the bucket, unseen and paid for, until they're thrown away
resource "aws_s3_bucket_lifecycle_configuration" "ota" {
  bucket = aws_s3_bucket.ota.id
  rule {
    id     = "drop-unfinished-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload { days_after_initiation = 1 }
  }
}

data "aws_iam_policy_document" "ota_cloudfront_reads" {
  statement {
    # Reason: without ListBucket, S3 answers 403 for a missing file, where the Updater expects 404
    actions   = ["s3:GetObject", "s3:ListBucket"]
    resources = [aws_s3_bucket.ota.arn, "${aws_s3_bucket.ota.arn}/*"]
    principals {
      type        = "Service"
      identifiers = ["cloudfront.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "AWS:SourceArn"
      values   = [aws_cloudfront_distribution.ota.arn]
    }
  }
}

resource "aws_s3_bucket_policy" "ota" {
  bucket = aws_s3_bucket.ota.id
  policy = data.aws_iam_policy_document.ota_cloudfront_reads.json
}

resource "aws_acm_certificate" "ota" {
  domain_name       = local.ota_host
  validation_method = "DNS"
}

# Waits until the validation record is live at Namecheap
resource "aws_acm_certificate_validation" "ota" {
  certificate_arn = aws_acm_certificate.ota.arn
}

resource "aws_cloudfront_origin_access_control" "ota" {
  name                              = "otium-ota"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

resource "aws_cloudfront_distribution" "ota" {
  comment         = "OTIUM's phone updates"
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100"
  aliases         = [local.ota_host]
  # Reason: / would otherwise answer with S3's listing of the bucket; nothing has this name, so it's a 404
  default_root_object = "index.html"

  origin {
    origin_id                = "s3"
    domain_name              = aws_s3_bucket.ota.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.ota.id
  }
  default_cache_behavior {
    target_origin_id       = "s3"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    # Reason: a phone must see a new list at once, and caching the zips saves nothing: S3 to CloudFront is free
    cache_policy_id = data.aws_cloudfront_cache_policy.disabled.id
  }
  restrictions {
    geo_restriction { restriction_type = "none" }
  }
  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.ota.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }
}

# The tower's publisher. Its access key is made by hand (readme.md): one made here would sit in the state file.
resource "aws_iam_user" "ota_publisher" {
  name = "otium-ota-publisher"
}

data "aws_iam_policy_document" "ota_publisher" {
  statement {
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.ota.arn]
  }
  statement {
    # Reason: s3cmd sends a 1.6 GB zip in parts and gives up an upload that fails by aborting it
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject", "s3:AbortMultipartUpload"]
    resources = ["${aws_s3_bucket.ota.arn}/*"]
  }
}

resource "aws_iam_user_policy" "ota_publisher" {
  name   = "publish"
  user   = aws_iam_user.ota_publisher.name
  policy = data.aws_iam_policy_document.ota_publisher.json
}

output "ota_edge" {
  value = aws_cloudfront_distribution.ota.domain_name
}

output "ota_validation_record" {
  value = one(aws_acm_certificate.ota.domain_validation_options)
}
