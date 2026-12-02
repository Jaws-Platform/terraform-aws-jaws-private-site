locals {
  # Modules take no tag map. Every resource inherits these through the
  # provider's default_tags, and each module adds `Component` (and `Name`).
  tags = {
    Organization = "acme"
    Project      = "platform"
    Environment  = "prod"
    Repository   = "acme/platform"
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

module "user_pool" {
  source = "../../"

  name        = "acme-platform"
  domain_name = "sign-in.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"

  users = {
    alice = { email = "user@example.com" }
  }

  groups = {
    guitar = ["alice"]
  }
}

output "user_pool_id" {
  value = module.user_pool.user_pool_id
}

output "issuer" {
  value = module.user_pool.issuer
}

output "sign_in_domain" {
  value = module.user_pool.sign_in_domain
}
