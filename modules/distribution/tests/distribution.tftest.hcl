mock_provider "aws" {
  override_during = plan

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [{
        domain_name           = "internal.example.com"
        resource_record_name  = "_abc.internal.example.com."
        resource_record_type  = "CNAME"
        resource_record_value = "_def.acm-validations.aws."
      }]
    }
  }

  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      id             = "E1234567890ABC"
      arn            = "arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"
      domain_name    = "d111111abcdef8.cloudfront.net"
      hosted_zone_id = "Z2FDTNDATAQYW2"
    }
  }

  mock_resource "aws_cloudfront_response_headers_policy" {
    defaults = {
      id = "11111111-1111-4111-8111-111111111111"
    }
  }

  mock_resource "aws_cloudfront_origin_request_policy" {
    defaults = {
      id = "22222222-2222-4222-8222-222222222222"
    }
  }

  # The two managed cache policies need no mock: they are looked up by ID, and
  # the ID is an input of the data source. Each OAC gets an ID of its own, so
  # the tests can tell which origin uses which.
  override_resource {
    target = aws_cloudfront_origin_access_control.site
    values = {
      id = "E0SITE00000000"
    }
  }

  override_resource {
    target = aws_cloudfront_origin_access_control.mirror["paperwork"]
    values = {
      id = "E0PAPERWORK000"
    }
  }
}

mock_provider "aws" {
  alias           = "wrong_region"
  override_during = plan

  mock_data "aws_region" {
    defaults = {
      region = "eu-west-1"
    }
  }
}

variables {
  bucket_name                 = "acme-internal"
  bucket_regional_domain_name = "acme-internal.s3.us-east-1.amazonaws.com"
  domain_name                 = "internal.example.com"
  zone_id                     = "Z0123456789ABCDEFGHIJ"
  viewer_request_lambda_arn   = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:3"

  # Out of order on purpose: the behaviors are sorted by pattern.
  mirrors = {
    paperwork = {
      bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
      folders                     = ["documents/formation/", "documents/compliance/"]
    }
  }
}

run "certificate_and_records" {
  command = plan

  assert {
    condition     = aws_acm_certificate.this.domain_name == "internal.example.com" && aws_acm_certificate.this.validation_method == "DNS"
    error_message = "the certificate must be DNS-validated for domain_name"
  }

  assert {
    condition     = length(aws_route53_record.validation) == 1 && aws_route53_record.validation["internal.example.com"].zone_id == "Z0123456789ABCDEFGHIJ"
    error_message = "a validation record must be created in the hosted zone"
  }

  assert {
    condition     = one(aws_cloudfront_distribution.this.viewer_certificate).acm_certificate_arn == "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
    error_message = "the distribution must use the validated certificate"
  }

  assert {
    condition     = aws_acm_certificate.this.tags["Component"] == "distribution" && aws_cloudfront_distribution.this.tags["Component"] == "distribution"
    error_message = "the certificate and the distribution must carry Component = distribution"
  }

  assert {
    condition = alltrue([
      for t in ["A", "AAAA"] :
      aws_route53_record.alias[t].name == "internal.example.com" && aws_route53_record.alias[t].zone_id == "Z0123456789ABCDEFGHIJ"
      && one(aws_route53_record.alias[t].alias).name == "d111111abcdef8.cloudfront.net"
      && one(aws_route53_record.alias[t].alias).zone_id == "Z2FDTNDATAQYW2"
    ])
    error_message = "A and AAAA alias records must point at the distribution"
  }

  assert {
    condition     = alltrue([for t in ["A", "AAAA"] : aws_route53_record.alias[t].allow_overwrite == true])
    error_message = "the alias records must take over an existing record of their name: a site moving accounts finds its records copied into the new zone"
  }

  assert {
    condition     = output.url == "https://internal.example.com"
    error_message = "url must be https://<domain_name>"
  }

  assert {
    condition     = output.distribution_id == "E1234567890ABC" && output.distribution_arn == "arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"
    error_message = "the distribution outputs must come from the distribution"
  }
}

run "distribution_settings" {
  command = plan

  assert {
    condition     = aws_cloudfront_distribution.this.enabled && aws_cloudfront_distribution.this.aliases == toset(["internal.example.com"])
    error_message = "the distribution must be enabled and aliased to domain_name"
  }

  assert {
    condition     = one(aws_cloudfront_distribution.this.viewer_certificate).minimum_protocol_version == "TLSv1.2_2021" && one(aws_cloudfront_distribution.this.viewer_certificate).ssl_support_method == "sni-only"
    error_message = "the viewer certificate must require TLSv1.2_2021 with SNI"
  }

  assert {
    condition     = aws_cloudfront_distribution.this.http_version == "http2and3" && aws_cloudfront_distribution.this.is_ipv6_enabled && aws_cloudfront_distribution.this.price_class == "PriceClass_100"
    error_message = "the distribution must enable HTTP/2, HTTP/3 and IPv6, on PriceClass_100"
  }

  # The edge function serves /index.html for /. A root object applied after
  # its rewrite would turn a folder listing (rewritten to the mirror's /) into
  # a GetObject of index.html.
  assert {
    condition     = aws_cloudfront_distribution.this.default_root_object == null || aws_cloudfront_distribution.this.default_root_object == ""
    error_message = "the distribution must have no default root object: it would break folder listings"
  }

  # CloudFront fetches a custom error page without running the viewer-request
  # function, so any error page would be served without the sign-in.
  assert {
    condition     = length(aws_cloudfront_distribution.this.custom_error_response) == 0
    error_message = "the distribution must have no custom error page: CloudFront would serve it without the sign-in"
  }

  assert {
    condition     = alltrue([for o in aws_cloudfront_distribution.this.origin : length(o.custom_origin_config) == 0])
    error_message = "every origin must be an S3 origin read through its OAC, with no custom_origin_config"
  }

  assert {
    condition     = one(aws_cloudfront_distribution.this.default_cache_behavior).origin_request_policy_id == null || one(aws_cloudfront_distribution.this.default_cache_behavior).origin_request_policy_id == ""
    error_message = "the default behavior must have no origin request policy: only mirror behaviors forward the listing query strings"
  }

  assert {
    condition = alltrue([
      for b in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      b.viewer_protocol_policy == "redirect-to-https"
      && b.allowed_methods == toset(["GET", "HEAD", "OPTIONS"])
      && b.cached_methods == toset(["GET", "HEAD"])
    ])
    error_message = "every behavior must redirect HTTP to HTTPS and allow only GET, HEAD and OPTIONS"
  }

  assert {
    condition     = one(aws_cloudfront_distribution.this.default_cache_behavior).target_origin_id == "s3-site"
    error_message = "the default behavior must target the site's origin"
  }

  assert {
    condition = one([
      for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "s3-site"
      ]).domain_name == "acme-internal.s3.us-east-1.amazonaws.com" && one([
      for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "s3-site"
    ]).origin_path == "/prod"
    error_message = "the site's origin must be the bucket's regional domain under /prod"
  }

  # Managed-CachingOptimized's ID, from the CloudFront Developer Guide.
  assert {
    condition     = one(aws_cloudfront_distribution.this.default_cache_behavior).cache_policy_id == "658327ea-f89d-4fab-a63d-7e88639e58f6"
    error_message = "the default behavior must use the managed CachingOptimized policy"
  }
}

run "origin_access_controls" {
  command = plan

  assert {
    condition     = aws_cloudfront_origin_access_control.site.name == "acme-internal/prod"
    error_message = "the site's OAC must be named <bucket_name>/prod (got ${aws_cloudfront_origin_access_control.site.name})"
  }

  assert {
    condition     = aws_cloudfront_origin_access_control.mirror["paperwork"].name == "acme-internal/files/paperwork"
    error_message = "a mirror's OAC must be named <bucket_name>/files/<key>, which no other site's or mirror's can equal (got ${aws_cloudfront_origin_access_control.mirror["paperwork"].name})"
  }

  assert {
    condition = alltrue([
      for oac in concat([aws_cloudfront_origin_access_control.site], values(aws_cloudfront_origin_access_control.mirror)) :
      oac.origin_access_control_origin_type == "s3" && oac.signing_behavior == "always" && oac.signing_protocol == "sigv4"
    ])
    error_message = "every OAC must sign every S3 request with sigv4"
  }

  assert {
    condition = one([
      for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "s3-site"
    ]).origin_access_control_id == aws_cloudfront_origin_access_control.site.id
    error_message = "the site's origin must use the site's OAC"
  }

  assert {
    condition = one([
      for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "s3-mirror-paperwork"
    ]).origin_access_control_id == aws_cloudfront_origin_access_control.mirror["paperwork"].id
    error_message = "a mirror's origin must use its own OAC"
  }
}

run "every_behavior_is_signed_in" {
  command = plan

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 2
    error_message = "the fixture must produce two ordered behaviors, or this run checks nothing"
  }

  assert {
    condition = alltrue([
      for b in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      length(b.lambda_function_association) == 1
      && one(b.lambda_function_association).event_type == "viewer-request"
      && one(b.lambda_function_association).lambda_arn == "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:3"
      && one(b.lambda_function_association).include_body == false
    ])
    error_message = "every behavior, the default and each ordered one, must run exactly the sign-in function on viewer request, without the body"
  }

  assert {
    condition = alltrue([
      for b in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      one(b.lambda_function_association).lambda_arn == output.viewer_request_lambda_arn
    ]) && output.viewer_request_lambda_arn == "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:3"
    error_message = "viewer_request_lambda_arn must be the function every behavior runs"
  }

  assert {
    condition = alltrue([
      for b in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      length(b.function_association) == 0
    ])
    error_message = "no behavior may have a CloudFront Function: it can't sit beside a Lambda@Edge viewer-request function"
  }

  assert {
    condition = alltrue([
      for f in fileset(path.module, "*.tf") :
      length(regexall("resource\\s+\"aws_cloudfront_function\"", file("${path.module}/${f}"))) == 0
    ])
    error_message = "the module must not create a CloudFront Function"
  }
}

run "mirror_behaviors" {
  command = plan

  assert {
    condition = [for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern] == [
      "/files/paperwork/documents/compliance/*",
      "/files/paperwork/documents/formation/*",
    ]
    error_message = "there must be one behavior per granted folder, sorted by pattern"
  }

  assert {
    condition     = output.mirror_path_patterns == tolist([for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern])
    error_message = "mirror_path_patterns must be the mirror behaviors' path patterns, in their order"
  }

  # 4135ea2d-... is Managed-CachingDisabled's ID, from the CloudFront
  # Developer Guide.
  assert {
    condition = alltrue([
      for b in aws_cloudfront_distribution.this.ordered_cache_behavior :
      b.target_origin_id == "s3-mirror-paperwork"
      && b.cache_policy_id == "4135ea2d-6df8-44a3-9df3-4b5a84be39ad"
      && b.origin_request_policy_id == "22222222-2222-4222-8222-222222222222"
    ])
    error_message = "each mirror behavior must target its mirror's origin, with CachingDisabled and the listing origin request policy"
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.origin) == 2
    error_message = "there must be one origin for the site and one for the mirror"
  }

  assert {
    condition = one([
      for o in aws_cloudfront_distribution.this.origin : o if o.origin_id == "s3-mirror-paperwork"
    ]).domain_name == "acme-paperwork.s3.us-east-1.amazonaws.com"
    error_message = "the mirror's origin must be the mirror bucket's regional domain"
  }

  assert {
    condition = alltrue([
      for o in aws_cloudfront_distribution.this.origin :
      o.origin_path == null || o.origin_path == "" if o.origin_id == "s3-mirror-paperwork"
    ])
    error_message = "the mirror's origin must have no origin path: the edge function strips /files/<key>/ and the folder is the key"
  }

  assert {
    condition     = output.mirror_path_prefixes == tomap({ paperwork = "/files/paperwork/" })
    error_message = "mirror_path_prefixes must map each mirror key to /files/<key>/"
  }
}

run "only_granted_folders_route_to_a_mirror" {
  command = plan

  assert {
    condition = alltrue([
      for wide in ["*", "/*", "/files/*", "/files/paperwork/*", "/files/paperwork/documents/*"] :
      !contains([for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern], wide)
    ])
    error_message = "no behavior may route anything wider than a granted folder to a mirror"
  }

  assert {
    condition = alltrue([
      for b in aws_cloudfront_distribution.this.ordered_cache_behavior :
      contains([for f in var.mirrors.paperwork.folders : "/files/paperwork/${f}*"], b.path_pattern)
    ])
    error_message = "every ordered behavior must be exactly /files/<key>/<granted folder>*"
  }

  assert {
    condition = alltrue([
      for b in aws_cloudfront_distribution.this.ordered_cache_behavior :
      endswith(b.path_pattern, "/*") && length(regexall("[*?]", trimsuffix(b.path_pattern, "*"))) == 0
    ])
    error_message = "a mirror pattern may have one wildcard only, the trailing * after the folder's /"
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == length(var.mirrors.paperwork.folders)
    error_message = "there must be exactly one behavior per granted folder"
  }
}

run "each_mirror_routes_to_its_own_bucket" {
  command = plan

  override_resource {
    target          = aws_cloudfront_origin_access_control.mirror["archive"]
    override_during = plan
    values = {
      id = "E0ARCHIVE00000"
    }
  }

  # Two mirrors granting the same folder name: a cross-wired behavior would
  # serve one bucket's documents under the other's prefix.
  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation/"]
      }
      archive = {
        bucket_regional_domain_name = "acme-archive.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation/"]
      }
    }
  }

  assert {
    condition = [for b in aws_cloudfront_distribution.this.ordered_cache_behavior : b.path_pattern] == [
      "/files/archive/documents/formation/*",
      "/files/paperwork/documents/formation/*",
    ]
    error_message = "each mirror must have its own behavior for the folder, under its own prefix, sorted by pattern"
  }

  assert {
    condition = output.mirror_path_patterns == tolist([
      "/files/archive/documents/formation/*",
      "/files/paperwork/documents/formation/*",
    ])
    error_message = "mirror_path_patterns must list every mirror's patterns, sorted"
  }

  assert {
    condition = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 2 && alltrue([
      for b in aws_cloudfront_distribution.this.ordered_cache_behavior :
      b.target_origin_id == "s3-mirror-${split("/", b.path_pattern)[2]}"
    ])
    error_message = "each mirror behavior must target its own mirror's origin"
  }

  assert {
    condition = (
      aws_cloudfront_origin_access_control.mirror["paperwork"].name == "acme-internal/files/paperwork"
      && aws_cloudfront_origin_access_control.mirror["archive"].name == "acme-internal/files/archive"
    )
    error_message = "each mirror must have its own OAC, named <bucket_name>/files/<key>"
  }

  assert {
    condition = alltrue([
      for k, m in var.mirrors :
      one([for o in aws_cloudfront_distribution.this.origin : o.domain_name if o.origin_id == "s3-mirror-${k}"]) == m.bucket_regional_domain_name
      && one([for o in aws_cloudfront_distribution.this.origin : o.origin_access_control_id if o.origin_id == "s3-mirror-${k}"]) == aws_cloudfront_origin_access_control.mirror[k].id
    ])
    error_message = "each mirror origin must be its own bucket, read through its own OAC"
  }
}

run "private_headers_everywhere" {
  command = plan

  assert {
    condition = alltrue([
      for b in concat(aws_cloudfront_distribution.this.default_cache_behavior, aws_cloudfront_distribution.this.ordered_cache_behavior) :
      b.response_headers_policy_id == aws_cloudfront_response_headers_policy.private.id
    ])
    error_message = "every behavior must use the private response headers policy"
  }

  assert {
    condition     = aws_cloudfront_response_headers_policy.private.name == "acme-internal-private"
    error_message = "the private policy must be named <bucket_name>-private"
  }

  assert {
    condition = toset([
      for h in one(aws_cloudfront_response_headers_policy.private.custom_headers_config).items :
      { header = h.header, value = h.value, override = h.override }
      ]) == toset([
      { header = "Cache-Control", value = "private, no-store", override = true },
      { header = "X-Robots-Tag", value = "noindex", override = true },
    ])
    error_message = "the custom headers must be exactly Cache-Control: private, no-store and X-Robots-Tag: noindex, both overriding the origin"
  }

  # The security headers are Managed-SecurityHeadersPolicy's, from the
  # CloudFront Developer Guide ("Use managed response headers policies",
  # SecurityHeadersPolicy, ID 67f7725c-6f97-4210-82d7-5512b31e9d03). Only
  # X-Content-Type-Options overrides the origin's value there.
  assert {
    condition = (
      one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).strict_transport_security).access_control_max_age_sec == 31536000
      && one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).strict_transport_security).include_subdomains == false
      && one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).strict_transport_security).preload == false
      && one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).strict_transport_security).override == false
    )
    error_message = "Strict-Transport-Security must be max-age=31536000, without includeSubDomains or preload, not overriding the origin"
  }

  assert {
    condition     = one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).content_type_options).override == true
    error_message = "X-Content-Type-Options: nosniff must override the origin, as the managed policy's does"
  }

  assert {
    condition = (
      one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).frame_options).frame_option == "SAMEORIGIN"
      && one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).frame_options).override == false
    )
    error_message = "X-Frame-Options must be SAMEORIGIN, not overriding the origin"
  }

  assert {
    condition = (
      one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).referrer_policy).referrer_policy == "strict-origin-when-cross-origin"
      && one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).referrer_policy).override == false
    )
    error_message = "Referrer-Policy must be strict-origin-when-cross-origin, not overriding the origin"
  }

  assert {
    condition = (
      one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).xss_protection).protection == true
      && one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).xss_protection).mode_block == true
      && one(one(aws_cloudfront_response_headers_policy.private.security_headers_config).xss_protection).override == false
    )
    error_message = "X-XSS-Protection must be 1; mode=block, not overriding the origin"
  }

  assert {
    condition     = length(one(aws_cloudfront_response_headers_policy.private.security_headers_config).content_security_policy) == 0
    error_message = "the managed policy sets no Content-Security-Policy, so neither does this one"
  }
}

run "listing_policy" {
  command = plan

  assert {
    condition     = aws_cloudfront_origin_request_policy.listing[0].name == "acme-internal-listing"
    error_message = "the listing policy must be named <bucket_name>-listing"
  }

  assert {
    condition = (
      one(aws_cloudfront_origin_request_policy.listing[0].query_strings_config).query_string_behavior == "whitelist"
      && one(one(aws_cloudfront_origin_request_policy.listing[0].query_strings_config).query_strings).items == toset(["list-type", "prefix", "delimiter", "continuation-token"])
    )
    error_message = "the listing policy must forward exactly list-type, prefix, delimiter and continuation-token"
  }

  assert {
    condition = (
      one(aws_cloudfront_origin_request_policy.listing[0].headers_config).header_behavior == "none"
      && one(aws_cloudfront_origin_request_policy.listing[0].cookies_config).cookie_behavior == "none"
    )
    error_message = "the listing policy must forward no headers and no cookies"
  }
}

run "comments_fit_cloudfronts_limit" {
  command = plan

  # A 203-character domain_name: every comment that names the domain must
  # still fit CloudFront's 128 characters.
  variables {
    domain_name = "${format("%063d", 0)}.${format("%063d", 1)}.${format("%063d", 2)}.example.com"
  }

  assert {
    condition     = length(var.domain_name) > 128
    error_message = "the fixture's domain_name must be longer than 128 characters, or this run checks nothing"
  }

  assert {
    condition = (
      length(aws_cloudfront_distribution.this.comment) <= 128
      && length(aws_cloudfront_response_headers_policy.private.comment) <= 128
      && length(aws_cloudfront_origin_request_policy.listing[0].comment) <= 128
    )
    error_message = "the distribution's and the policies' comments must fit CloudFront's 128 characters"
  }
}

run "no_mirrors" {
  command = plan

  variables {
    mirrors = {}
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 0
    error_message = "without mirrors there must be no ordered behavior"
  }

  assert {
    condition     = length(aws_cloudfront_origin_request_policy.listing) == 0
    error_message = "without mirrors there must be no listing policy"
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.origin) == 1 && length(aws_cloudfront_origin_access_control.mirror) == 0
    error_message = "without mirrors there must be one origin, the site's, and no mirror OAC"
  }

  assert {
    condition     = length(output.mirror_path_prefixes) == 0
    error_message = "without mirrors mirror_path_prefixes must be empty"
  }

  assert {
    condition     = length(output.mirror_path_patterns) == 0
    error_message = "without mirrors mirror_path_patterns must be empty"
  }
}

run "accepts_twenty_four_folders" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = [for i in range(12) : format("folder-%02d/", i)]
      }
      archive = {
        bucket_regional_domain_name = "acme-archive.s3.us-east-1.amazonaws.com"
        folders                     = [for i in range(12) : format("folder-%02d/", i)]
      }
    }
  }

  assert {
    condition     = length(aws_cloudfront_distribution.this.ordered_cache_behavior) == 24
    error_message = "24 granted folders, the module's cap, must plan"
  }
}

run "rejects_too_many_folders" {
  command = plan

  # Every other rule holds, so the cap is what fails, with
  # "This module serves at most 24 mirror folders per distribution."
  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = [for i in range(13) : format("folder-%02d/", i)]
      }
      archive = {
        bucket_regional_domain_name = "acme-archive.s3.us-east-1.amazonaws.com"
        folders                     = [for i in range(12) : format("folder-%02d/", i)]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_an_unqualified_lambda" {
  command = plan

  variables {
    viewer_request_lambda_arn = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in"
  }

  expect_failures = [var.viewer_request_lambda_arn]
}

run "rejects_latest" {
  command = plan

  variables {
    viewer_request_lambda_arn = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:$LATEST"
  }

  expect_failures = [var.viewer_request_lambda_arn]
}

run "rejects_another_region" {
  command = plan

  variables {
    viewer_request_lambda_arn = "arn:aws:lambda:eu-west-1:123456789012:function:acme-internal-sign-in:3"
  }

  expect_failures = [var.viewer_request_lambda_arn]
}

run "rejects_a_root_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_an_empty_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = [""]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_folder_without_a_trailing_slash" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_parent_segment" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/../"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_wildcard_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/*/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_question_mark_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/form?tion/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_current_folder_segment" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/./"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_wildcard_mirror_key" {
  command = plan

  variables {
    mirrors = {
      "*" = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_punctuation_outside_the_folder_set" {
  command = plan

  # Only letters, digits, `.`, `_` and `-`: `+` is ambiguous in S3 paths, and
  # jaws-foundation's cloudfront_readers accepts nothing wider.
  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/tax+returns/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_overlapping_folders" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/", "documents/formation/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_repeated_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation/", "documents/formation/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_mirror_without_folders" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = []
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_bad_mirror_key" {
  command = plan

  variables {
    mirrors = {
      Paper_Work = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_bad_mirror_domain" {
  command = plan

  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.amazonaws.com/"
        folders                     = ["documents/formation/"]
      }
    }
  }

  expect_failures = [var.mirrors]
}

run "accepts_a_sixty_four_character_access_control_name" {
  command = plan

  # 50 + len("/files/") 7 + len("archive") 7 = 64 characters, the OAC name's
  # limit.
  variables {
    bucket_name                 = "acme-a-bucket-name-of-exactly-fifty-characters-xyz"
    bucket_regional_domain_name = "acme-a-bucket-name-of-exactly-fifty-characters-xyz.s3.us-east-1.amazonaws.com"
    mirrors = {
      archive = {
        bucket_regional_domain_name = "acme-archive.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation/"]
      }
    }
  }

  assert {
    condition     = length(aws_cloudfront_origin_access_control.mirror["archive"].name) == 64
    error_message = "a mirror OAC name of exactly 64 characters must plan"
  }
}

run "rejects_a_long_mirror_access_control_name" {
  command = plan

  # 50 + len("/files/") 7 + len("paperwork") 9 = 66 characters, over the OAC
  # name's 64.
  variables {
    bucket_name                 = "acme-a-bucket-name-of-exactly-fifty-characters-xyz"
    bucket_regional_domain_name = "acme-a-bucket-name-of-exactly-fifty-characters-xyz.s3.us-east-1.amazonaws.com"
  }

  expect_failures = [aws_cloudfront_origin_access_control.mirror]
}

run "rejects_a_long_site_access_control_name" {
  command = plan

  # 60 + "/prod" = 65 characters, over the OAC name's 64.
  variables {
    bucket_name                 = "acme-a-bucket-name-of-exactly-sixty-characters-abcdefghijklm"
    bucket_regional_domain_name = "acme-a-bucket-name-of-exactly-sixty-characters-abcdefghijklm.s3.us-east-1.amazonaws.com"
    mirrors                     = {}
  }

  expect_failures = [aws_cloudfront_origin_access_control.site]
}

run "rejects_a_bad_domain_name" {
  command = plan

  variables {
    domain_name = "Internal.Example.Com."
  }

  expect_failures = [var.domain_name]
}

run "refuses_other_regions" {
  command = plan

  providers = {
    aws = aws.wrong_region
  }

  # The distribution depends on the certificate, so only the certificate's
  # precondition is evaluated once that one fails.
  expect_failures = [aws_acm_certificate.this]
}
