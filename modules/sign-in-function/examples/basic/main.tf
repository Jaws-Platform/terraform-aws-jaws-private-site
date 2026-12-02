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

module "sign_in_function" {
  source = "../../"

  name = "acme-internal-sign-in"

  # The user-pool module's outputs.
  user_pool_id   = "us-east-1_AbCdEfGhI"
  issuer         = "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEfGhI"
  sign_in_domain = "sign-in.example.com"

  site_domain = "internal.example.com"
  group       = "acme-internal"

  # The same keys and folders as the distribution's mirrors: the function
  # serves /files/paperwork/documents/formation/... from that mirror.
  mirrors = {
    paperwork = ["documents/formation/", "documents/compliance/"]
  }
}

# The distribution's viewer_request_lambda_arn.
output "qualified_arn" {
  value = module.sign_in_function.qualified_arn
}

output "client_id" {
  value = module.sign_in_function.client_id
}

output "function_name" {
  value = module.sign_in_function.function_name
}
