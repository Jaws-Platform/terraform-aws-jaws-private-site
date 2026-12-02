data "aws_region" "current" {}

locals {
  component = "user-pool"

  region_ok      = data.aws_region.current.region == "us-east-1"
  region_message = "user-pool must be deployed in us-east-1 (the sign-in domain's certificate lives there); the current region is ${data.aws_region.current.region}."

  tags = {
    Component = local.component
  }

  memberships = {
    for pair in flatten([
      for group, members in var.groups : [
        for member in members : { group = group, user = member }
      ]
    ]) : "${pair.group}/${pair.user}" => pair
  }
}

# --- User pool -------------------------------------------------------------

resource "aws_cognito_user_pool" "this" {
  name                = var.name
  user_pool_tier      = "ESSENTIALS"
  deletion_protection = "ACTIVE"
  mfa_configuration   = "ON"

  auto_verified_attributes = ["email"]

  admin_create_user_config {
    allow_admin_create_user_only = true
  }

  software_token_mfa_configuration {
    enabled = true
  }

  # Passkeys (WEB_AUTHN) are left out on purpose: with MFA required, Cognito
  # only accepts WEB_AUTHN as a first factor when the passkey itself counts as
  # the MFA (FactorConfiguration = MULTI_FACTOR_WITH_USER_VERIFICATION), which
  # the AWS provider cannot set. See the README.
  sign_in_policy {
    allowed_first_auth_factors = ["PASSWORD"]
  }

  account_recovery_setting {
    recovery_mechanism {
      name     = "verified_email"
      priority = 1
    }
  }

  # With email auto-verified, an unverified self-service change would drop the
  # verified recovery address and put an unverified one in ID tokens.
  user_attribute_update_settings {
    attributes_require_verification_before_update = ["email"]
  }

  username_configuration {
    case_sensitive = false
  }

  tags = merge(local.tags, { Name = var.name })

  lifecycle {
    prevent_destroy = true

    precondition {
      condition     = local.region_ok
      error_message = local.region_message
    }
  }
}

# --- Sign-in domain --------------------------------------------------------

resource "aws_acm_certificate" "this" {
  domain_name       = var.domain_name
  validation_method = "DNS"

  tags = merge(local.tags, { Name = var.domain_name })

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

resource "aws_cognito_user_pool_domain" "this" {
  domain       = var.domain_name
  user_pool_id = aws_cognito_user_pool.this.id
  # The validation resource's ARN (not the certificate's) orders the domain
  # after the certificate is issued.
  certificate_arn       = aws_acm_certificate_validation.this.certificate_arn
  managed_login_version = 2
}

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
    name                   = aws_cognito_user_pool_domain.this.cloudfront_distribution
    zone_id                = aws_cognito_user_pool_domain.this.cloudfront_distribution_zone_id
    evaluate_target_health = false
  }
}

# --- Users and groups ------------------------------------------------------

resource "aws_cognito_user" "this" {
  for_each = var.users

  user_pool_id             = aws_cognito_user_pool.this.id
  username                 = each.key
  desired_delivery_mediums = ["EMAIL"]

  # An administrator's emergency `admin-disable-user` must survive later
  # applies: the provider's `enabled` defaults to true and would re-enable the
  # user. (Not observable in terraform test.)
  lifecycle {
    ignore_changes = [enabled]
  }

  attributes = {
    email          = each.value.email
    email_verified = "true"
  }
}

resource "aws_cognito_user_group" "this" {
  for_each = var.groups

  user_pool_id = aws_cognito_user_pool.this.id
  name         = each.key
  description  = "Members of the ${each.key} site"
}

resource "aws_cognito_user_in_group" "this" {
  for_each = local.memberships

  user_pool_id = aws_cognito_user_pool.this.id
  group_name   = aws_cognito_user_group.this[each.value.group].name
  username     = aws_cognito_user.this[each.value.user].username
}
