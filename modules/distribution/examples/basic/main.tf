locals {
  # Modules take no tag map. Every resource inherits these through the
  # provider's default_tags, and each module adds `Component` (and `Name`).
  tags = {
    Organization = "acme"
    Project      = "internal"
    Environment  = "prod"
    Repository   = "acme/internal"
    ManagedBy    = "terraform"
    Owner        = "platform-team"
  }
}

provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = local.tags
  }
}

module "distribution" {
  source = "../../"

  bucket_name                 = "acme-internal"
  bucket_regional_domain_name = "acme-internal.s3.us-east-1.amazonaws.com"
  domain_name                 = "internal.example.com"
  zone_id                     = "Z0123456789ABCDEFGHIJ"

  # A published version of the sign-in function, never $LATEST.
  viewer_request_lambda_arn = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"

  # Served at /files/paperwork/documents/formation/ and
  # /files/paperwork/documents/compliance/, and nothing else of that bucket.
  mirrors = {
    paperwork = {
      bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
      folders                     = ["documents/formation/", "documents/compliance/"]
    }
  }
}

output "distribution_id" {
  value = module.distribution.distribution_id
}

output "distribution_arn" {
  value = module.distribution.distribution_arn
}

output "url" {
  value = module.distribution.url
}

output "mirror_path_prefixes" {
  value = module.distribution.mirror_path_prefixes
}
