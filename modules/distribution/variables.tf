variable "bucket_name" {
  description = "Name of the site's bucket (output `name` of `site-bucket`, `<name_root>-<project>`). It names the distribution's origin access controls and policies."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.bucket_name)) && length(var.bucket_name) >= 3 && length(var.bucket_name) <= 63
    error_message = "bucket_name must be the site bucket's name as site-bucket makes it: 3-63 lowercase letters, digits and single hyphens, for example `acme-internal`."
  }
}

variable "bucket_regional_domain_name" {
  description = "Regional domain name of the site's bucket (output `regional_domain_name` of `site-bucket`). The site is served from its `prod/` prefix."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9.-]+\\.s3\\.[a-z0-9-]+\\.amazonaws\\.com$", var.bucket_regional_domain_name))
    error_message = "bucket_regional_domain_name must look like `<bucket>.s3.<region>.amazonaws.com`."
  }
}

variable "domain_name" {
  description = "FQDN the site is served on, for example `internal.example.com`. An ACM certificate is issued for exactly this name."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.domain_name))
    error_message = "domain_name must be a lowercase FQDN without a trailing dot (e.g. `internal.example.com`)."
  }
}

variable "zone_id" {
  description = "Route 53 hosted zone ID that contains `domain_name`. Validation and alias records are created in it."
  type        = string

  validation {
    condition     = can(regex("^Z[A-Z0-9]{5,31}$", var.zone_id))
    error_message = "zone_id must be a Route 53 hosted zone ID (e.g. `Z0123456789ABCDEFGHIJ`)."
  }
}

variable "viewer_request_lambda_arn" {
  description = "Version-qualified ARN of the Lambda@Edge sign-in function (output of `sign-in-function`), run on viewer request for every behavior. It must be a published version in `us-east-1`: CloudFront refuses `$LATEST` and unqualified ARNs."
  type        = string

  validation {
    condition     = can(regex("^arn:aws:lambda:us-east-1:[0-9]{12}:function:[A-Za-z0-9_-]{1,64}:[0-9]+$", var.viewer_request_lambda_arn))
    error_message = "viewer_request_lambda_arn must be a published version of a function in us-east-1, ending in its version number, for example `arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:3`. An unqualified ARN, `$LATEST` and an alias are refused."
  }
}

variable "mirrors" {
  description = <<-EOT
    Other private buckets whose granted folders the site serves, keyed by the mirror's project key (kebab-case). Each folder is a key prefix of the mirror's bucket ending in `/`, for example `documents/formation/`, and is served at `/files/<key>/<folder>`. Only those folders are routed to the mirror: every other path under `/files/<key>/` falls to the site. This module serves at most 24 folders in total, across every mirror.
  EOT
  type = map(object({
    bucket_regional_domain_name = string
    folders                     = list(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.mirrors) : can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", key))])
    error_message = "Each key of mirrors must be the mirror's project key in kebab-case: lowercase letters, digits and single hyphens, for example `paperwork`."
  }

  validation {
    condition = alltrue([
      for mirror in values(var.mirrors) :
      can(regex("^[a-z0-9.-]+\\.s3\\.[a-z0-9-]+\\.amazonaws\\.com$", mirror.bucket_regional_domain_name))
    ])
    error_message = "Each mirror's bucket_regional_domain_name must look like `<bucket>.s3.<region>.amazonaws.com`."
  }

  validation {
    condition     = alltrue([for mirror in values(var.mirrors) : length(mirror.folders) > 0])
    error_message = "Each mirror must grant at least one folder; leave out a mirror that grants none."
  }

  # Folder names become CloudFront path patterns, in which * and ? are
  # wildcards, and jaws-foundation's cloudfront_readers grants the same
  # folders. Letters, digits, `.`, `_` and `-` are the one set both accept, and
  # none of them is a wildcard: a pattern can never match more than the folder.
  validation {
    condition = alltrue(flatten([
      for mirror in values(var.mirrors) : [
        for folder in mirror.folders :
        can(regex("^([A-Za-z0-9._-]+/)+$", folder))
        && !contains(split("/", folder), "..")
        && !contains(split("/", folder), ".")
      ]
    ]))
    error_message = "Each folder must be a key prefix ending in `/`, for example `documents/formation/`: not the bucket's root, no leading `/`, no empty, `.` or `..` segment, and only ASCII letters, digits, `.`, `_` and `-` in each segment (so no `*` or `?`, which CloudFront treats as wildcards, and no spaces or other punctuation)."
  }

  validation {
    condition = alltrue(flatten([
      for mirror in values(var.mirrors) : [
        for i, a in mirror.folders : [
          for j, b in mirror.folders : i == j || !startswith(a, b)
        ]
      ]
    ]))
    error_message = "No two folders of one mirror may overlap or repeat: grant either `documents/` or `documents/formation/`, not both."
  }

  validation {
    condition     = length(flatten([for mirror in values(var.mirrors) : mirror.folders])) <= 24
    error_message = "This module serves at most 24 mirror folders per distribution."
  }
}
