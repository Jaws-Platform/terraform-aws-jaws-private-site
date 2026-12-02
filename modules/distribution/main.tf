data "aws_region" "current" {}

# The managed cache policies are looked up by the fixed IDs that the CloudFront
# Developer Guide gives them ("Use managed cache policies"), not by name: the
# lookup still fails the plan if a policy doesn't exist, and the tests can see
# which policy each behavior uses (a mocked lookup by name has no ID).
data "aws_cloudfront_cache_policy" "caching_optimized" {
  id = local.managed_cache_policy_ids["Managed-CachingOptimized"]
}

data "aws_cloudfront_cache_policy" "caching_disabled" {
  id = local.managed_cache_policy_ids["Managed-CachingDisabled"]
}

locals {
  component = "distribution"

  managed_cache_policy_ids = {
    "Managed-CachingOptimized" = "658327ea-f89d-4fab-a63d-7e88639e58f6"
    "Managed-CachingDisabled"  = "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
  }

  region_ok      = data.aws_region.current.region == "us-east-1"
  region_message = "distribution must be deployed in us-east-1 (CloudFront certificates and Lambda@Edge functions live there); the current region is ${data.aws_region.current.region}."

  # The site is served from the bucket's prod/ prefix.
  origin_path = "/prod"

  # A constant: no mirror's origin ID (s3-mirror-<key>) can equal it.
  site_origin_id = "s3-site"

  # OAC names are unique per account and at most 64 characters. The site's has
  # a slash, which no mirror's can, so none of them collide.
  site_oac_name = "${var.bucket_name}${local.origin_path}"
  mirror_oac_names = {
    for key in keys(var.mirrors) : key => "${var.bucket_name}-${key}"
  }

  # Each mirror is served under its own prefix, which the edge function strips
  # before the request reaches the mirror's bucket.
  mirror_path_prefixes = tomap({
    for key in keys(var.mirrors) : key => "/files/${key}/"
  })

  # One cache behavior per mirror and granted folder, keyed by its path
  # pattern. Folders never overlap within a mirror (validated) and prefixes
  # never overlap across mirrors, so the keys are unique.
  mirror_behaviors = merge([
    for key, mirror in var.mirrors : {
      for folder in mirror.folders : "${local.mirror_path_prefixes[key]}${folder}*" => {
        origin_id = "s3-mirror-${key}"
      }
    }
  ]...)

  # CloudFront's limit on a distribution's and a policy's comment.
  comment_max_length = 128

  tags = {
    Component = local.component
  }
}

# --- TLS certificate -------------------------------------------------------

resource "aws_acm_certificate" "this" {
  domain_name       = var.domain_name
  validation_method = "DNS"

  tags = local.tags

  lifecycle {
    create_before_destroy = true

    precondition {
      condition     = local.region_ok
      error_message = local.region_message
    }
  }
}

resource "aws_route53_record" "validation" {
  for_each = {
    for dvo in aws_acm_certificate.this.domain_validation_options : dvo.domain_name => {
      name   = dvo.resource_record_name
      record = dvo.resource_record_value
      type   = dvo.resource_record_type
    }
  }

  zone_id         = var.zone_id
  name            = each.value.name
  type            = each.value.type
  ttl             = 60
  records         = [each.value.record]
  allow_overwrite = true
}

resource "aws_acm_certificate_validation" "this" {
  certificate_arn         = aws_acm_certificate.this.arn
  validation_record_fqdns = [for r in aws_route53_record.validation : r.fqdn]
}

# --- Origin access ---------------------------------------------------------

resource "aws_cloudfront_origin_access_control" "site" {
  name                              = local.site_oac_name
  description                       = "OAC for ${var.domain_name}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"

  lifecycle {
    precondition {
      condition     = length(local.site_oac_name) <= 64
      error_message = "The site's origin access control would be named `${local.site_oac_name}`, over CloudFront's 64 characters: use a bucket_name of at most 59."
    }
  }
}

resource "aws_cloudfront_origin_access_control" "mirror" {
  for_each = var.mirrors

  name                              = local.mirror_oac_names[each.key]
  description                       = "OAC for mirror ${each.key} of ${var.domain_name}"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"

  lifecycle {
    precondition {
      condition     = length(local.mirror_oac_names[each.key]) <= 64
      error_message = "Mirror ${each.key}'s origin access control would be named `${local.mirror_oac_names[each.key]}`, over CloudFront's 64 characters: shorten the mirror's key or bucket_name."
    }
  }
}

# --- Policies --------------------------------------------------------------

# The security headers are Managed-SecurityHeadersPolicy's, as the CloudFront
# Developer Guide lists them ("Use managed response headers policies"), with
# the same origin overrides: only X-Content-Type-Options replaces the origin's.
# The custom headers keep every response out of browser caches and indexes,
# whatever the origin says.
resource "aws_cloudfront_response_headers_policy" "private" {
  name    = "${var.bucket_name}-private"
  comment = substr("Security headers, no browser caching, no indexing: ${var.domain_name}", 0, local.comment_max_length)

  security_headers_config {
    content_type_options {
      override = true
    }

    frame_options {
      frame_option = "SAMEORIGIN"
      override     = false
    }

    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = false
    }

    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = false
      preload                    = false
      override                   = false
    }

    xss_protection {
      protection = true
      mode_block = true
      override   = false
    }
  }

  custom_headers_config {
    items {
      header   = "Cache-Control"
      value    = "private, no-store"
      override = true
    }

    items {
      header   = "X-Robots-Tag"
      value    = "noindex"
      override = true
    }
  }
}

# A listing is a request the edge function rewrites to the mirror bucket's
# root, `/?list-type=2&prefix=<folder>&delimiter=/`, which the OAC signs as
# ListObjectsV2. These are the only query strings S3 needs for it.
resource "aws_cloudfront_origin_request_policy" "listing" {
  count = length(var.mirrors) > 0 ? 1 : 0

  name    = "${var.bucket_name}-listing"
  comment = substr("ListObjectsV2's query strings only, for folder listings: ${var.domain_name}", 0, local.comment_max_length)

  headers_config {
    header_behavior = "none"
  }

  cookies_config {
    cookie_behavior = "none"
  }

  query_strings_config {
    query_string_behavior = "whitelist"

    query_strings {
      items = ["continuation-token", "delimiter", "list-type", "prefix"]
    }
  }
}

# --- CloudFront ------------------------------------------------------------

# No default root object: the edge function rewrites `/` to `/index.html` on
# the site's paths, and it rewrites a folder listing to the mirror bucket's
# root, `/`. A root object applied after that rewrite would turn every listing
# into a GetObject of index.html.
resource "aws_cloudfront_distribution" "this" {
  enabled         = true
  comment         = substr(var.domain_name, 0, local.comment_max_length)
  aliases         = [var.domain_name]
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100"

  origin {
    origin_id                = local.site_origin_id
    domain_name              = var.bucket_regional_domain_name
    origin_path              = local.origin_path
    origin_access_control_id = aws_cloudfront_origin_access_control.site.id
  }

  # No origin path: the edge function strips /files/<key>/, and what is left
  # is the object's own key in the mirror's bucket.
  dynamic "origin" {
    for_each = var.mirrors

    content {
      origin_id                = "s3-mirror-${origin.key}"
      domain_name              = origin.value.bucket_regional_domain_name
      origin_access_control_id = aws_cloudfront_origin_access_control.mirror[origin.key].id
    }
  }

  # Every path that no mirror behavior matches, including /files/<key>/
  # outside the granted folders, comes here and gets the site's 404.
  default_cache_behavior {
    target_origin_id       = local.site_origin_id
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    cache_policy_id            = data.aws_cloudfront_cache_policy.caching_optimized.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.private.id

    lambda_function_association {
      event_type   = "viewer-request"
      lambda_arn   = var.viewer_request_lambda_arn
      include_body = false
    }
  }

  # One behavior per granted folder, sorted by pattern so the plan is stable.
  # Nothing is cached, errors included (below), so a replaced or just-uploaded
  # document and a folder listing are never served stale.
  dynamic "ordered_cache_behavior" {
    for_each = [for pattern in sort(keys(local.mirror_behaviors)) : {
      path_pattern = pattern
      origin_id    = local.mirror_behaviors[pattern].origin_id
    }]

    content {
      path_pattern           = ordered_cache_behavior.value.path_pattern
      target_origin_id       = ordered_cache_behavior.value.origin_id
      viewer_protocol_policy = "redirect-to-https"
      allowed_methods        = ["GET", "HEAD", "OPTIONS"]
      cached_methods         = ["GET", "HEAD"]
      compress               = true

      cache_policy_id            = data.aws_cloudfront_cache_policy.caching_disabled.id
      origin_request_policy_id   = aws_cloudfront_origin_request_policy.listing[0].id
      response_headers_policy_id = aws_cloudfront_response_headers_policy.private.id

      lambda_function_association {
        event_type   = "viewer-request"
        lambda_arn   = var.viewer_request_lambda_arn
        include_body = false
      }
    }
  }

  # S3 answers 403 (not 404) for a missing key when the reader may not list
  # where it would be, so both map to the site's 404 page. Errors are never
  # cached: a just-uploaded document must not stay a 404, and every folder
  # listing reaches the origin as `/`, so one listing's cached error would be
  # served for another.
  custom_error_response {
    error_code            = 403
    response_code         = 404
    response_page_path    = "/404.html"
    error_caching_min_ttl = 0
  }

  custom_error_response {
    error_code            = 404
    response_code         = 404
    response_page_path    = "/404.html"
    error_caching_min_ttl = 0
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.this.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  tags = local.tags

  lifecycle {
    precondition {
      condition     = local.region_ok
      error_message = local.region_message
    }
  }
}

# --- DNS -------------------------------------------------------------------

resource "aws_route53_record" "alias" {
  for_each = toset(["A", "AAAA"])

  zone_id = var.zone_id
  name    = var.domain_name
  type    = each.key

  # Take over a record of the same name that this stack does not own: when a
  # site moves to another account, its records are first copied into the new
  # account's zone, so the name keeps resolving until this stack replaces them.
  allow_overwrite = true

  alias {
    name                   = aws_cloudfront_distribution.this.domain_name
    zone_id                = aws_cloudfront_distribution.this.hosted_zone_id
    evaluate_target_health = false
  }
}
