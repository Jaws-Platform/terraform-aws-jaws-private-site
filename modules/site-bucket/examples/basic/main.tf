provider "aws" {
  region = "us-east-1"

  default_tags {
    tags = {
      Organization = "acme"
      Project      = "internal"
      ManagedBy    = "terraform"
    }
  }
}

module "site_bucket" {
  source = "../../"

  name_root = "acme"
  project   = "internal"

  # The first admin is the role that applies this bucket: it must be listed.
  admin_principal_arns     = ["arn:aws:iam::123456789012:role/acme-internal-apply"] # the role that applies this bucket
  writer_principal_arns    = ["arn:aws:iam::123456789012:role/acme-internal-sync"]
  reader_distribution_arns = ["arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"]
}

output "bucket_name" {
  value = module.site_bucket.name
}

output "bucket_arn" {
  value = module.site_bucket.arn
}

output "bucket_regional_domain_name" {
  value = module.site_bucket.regional_domain_name
}
