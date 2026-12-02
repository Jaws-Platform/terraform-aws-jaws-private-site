# The whole picture: the platform's user pool, and one private site that signs
# in against it and serves two folders of another private bucket.

locals {
  name_root = "acme"
  project   = "internal"

  # Modules take no tag map. Every resource inherits these through the
  # provider's default_tags, and each module adds `Component` (and `Name`).
  tags = {
    Organization = local.name_root
    Project      = local.project
    Environment  = "prod"
    Repository   = "acme/internal"
    ManagedBy    = "terraform"
    Owner        = "platform-team"
  }
}

provider "aws" {
  region = "us-east-1" # the only supported region

  default_tags {
    tags = local.tags
  }
}

# Once for the platform: every private site signs in against this pool. Each
# site has a group, named here after its project, holding the users who may
# read it.
module "user_pool" {
  source = "../../modules/user-pool"

  name        = "${local.name_root}-platform"
  domain_name = "sign-in.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"

  users = {
    alice = { email = "user@example.com" }
  }

  groups = {
    (local.project) = ["alice"]
  }
}

module "private_site" {
  source = "../../"

  name_root   = local.name_root
  project     = local.project
  domain_name = "internal.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"

  # The role that applies this configuration must be an admin of the bucket,
  # or it can't change the bucket's policy again.
  admin_principal_arns  = ["arn:aws:iam::123456789012:role/acme-platform-apply"]
  writer_principal_arns = ["arn:aws:iam::123456789012:role/acme-internal-sync"]

  user_pool = {
    id             = module.user_pool.user_pool_id
    issuer         = module.user_pool.issuer
    sign_in_domain = module.user_pool.sign_in_domain
  }
  group = local.project

  # Served at /files/paperwork/documents/formation/ and
  # /files/paperwork/documents/compliance/, and nothing else of that bucket.
  # The paperwork bucket's policy must grant them: see mirror_readers below.
  mirrors = {
    paperwork = {
      bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
      folders                     = ["documents/formation/", "documents/compliance/"]
    }
  }
}

output "url" {
  value = module.private_site.url
}

output "bucket_name" {
  value = module.private_site.bucket_name
}

output "distribution_id" {
  value = module.private_site.distribution_id
}

# What the paperwork bucket must grant: pass it to that bucket's
# jaws-foundation private-bucket as `cloudfront_readers = [<this>]`.
output "paperwork_reader" {
  value = module.private_site.mirror_readers["paperwork"]
}
