mock_provider "aws" {
  override_during = plan

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_resource "aws_cognito_user_pool" {
    defaults = {
      id  = "us-east-1_AbCdEfGhI"
      arn = "arn:aws:cognito-idp:us-east-1:123456789012:userpool/us-east-1_AbCdEfGhI"
    }
  }

  mock_resource "aws_cognito_user_pool_domain" {
    defaults = {
      cloudfront_distribution         = "d111111abcdef8.cloudfront.net"
      cloudfront_distribution_zone_id = "Z2FDTNDATAQYW2"
    }
  }

  mock_resource "aws_acm_certificate" {
    defaults = {
      arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
      domain_validation_options = [{
        domain_name           = "sign-in.example.com"
        resource_record_name  = "_abc.sign-in.example.com."
        resource_record_type  = "CNAME"
        resource_record_value = "_def.acm-validations.aws."
      }]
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
  name        = "acme-platform"
  domain_name = "sign-in.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"
  users = {
    alice = { email = "alice@example.com" }
    bob   = { email = "bob@example.com" }
  }
  groups = {
    guitar = ["alice"]
  }
}

run "pool_is_locked_down" {
  command = plan

  assert {
    condition     = aws_cognito_user_pool.this.name == "acme-platform" && aws_cognito_user_pool.this.user_pool_tier == "ESSENTIALS"
    error_message = "pool must be named and on the ESSENTIALS tier"
  }

  assert {
    condition     = aws_cognito_user_pool.this.deletion_protection == "ACTIVE"
    error_message = "deletion protection must be ACTIVE"
  }

  assert {
    condition     = aws_cognito_user_pool.this.admin_create_user_config[0].allow_admin_create_user_only == true
    error_message = "self sign-up must be off"
  }

  assert {
    condition     = aws_cognito_user_pool.this.mfa_configuration == "ON" && aws_cognito_user_pool.this.software_token_mfa_configuration[0].enabled == true
    error_message = "MFA must be ON with software tokens"
  }

  assert {
    condition     = toset(aws_cognito_user_pool.this.sign_in_policy[0].allowed_first_auth_factors) == toset(["PASSWORD"]) && length(aws_cognito_user_pool.this.web_authn_configuration) == 0
    error_message = "first factor must be PASSWORD only: WEB_AUTHN cannot coexist with MFA ON in this provider"
  }

  assert {
    condition     = [for r in aws_cognito_user_pool.this.account_recovery_setting[0].recovery_mechanism : r.name] == ["verified_email"]
    error_message = "recovery must be by verified email only"
  }

  assert {
    condition     = toset(aws_cognito_user_pool.this.user_attribute_update_settings[0].attributes_require_verification_before_update) == toset(["email"])
    error_message = "an email change must be verified before it takes effect"
  }

  assert {
    condition     = length(aws_cognito_user_pool.this.device_configuration) == 0 && toset(aws_cognito_user_pool.this.auto_verified_attributes) == toset(["email"])
    error_message = "remembered devices (an MFA bypass) must stay off, and only email is auto-verified"
  }

  assert {
    condition     = aws_cognito_user_pool.this.username_configuration[0].case_sensitive == false
    error_message = "usernames must not be case sensitive"
  }

  assert {
    condition     = aws_cognito_user_pool.this.tags["Component"] == "user-pool" && aws_cognito_user_pool.this.tags["Name"] == "acme-platform"
    error_message = "pool must be tagged Component and Name"
  }
}

run "domain_and_records" {
  command = plan

  assert {
    condition     = aws_acm_certificate.this.domain_name == "sign-in.example.com" && aws_acm_certificate.this.validation_method == "DNS"
    error_message = "certificate must be DNS-validated for domain_name"
  }

  assert {
    condition     = aws_acm_certificate.this.tags["Component"] == "user-pool"
    error_message = "certificate must be tagged Component"
  }

  assert {
    condition     = length(aws_route53_record.validation) == 1 && aws_route53_record.validation["sign-in.example.com"].zone_id == "Z0123456789ABCDEFGHIJ"
    error_message = "one validation record in the zone"
  }

  assert {
    condition     = aws_cognito_user_pool_domain.this.domain == "sign-in.example.com" && aws_cognito_user_pool_domain.this.managed_login_version == 2
    error_message = "domain must be domain_name with managed login v2"
  }

  assert {
    condition     = aws_cognito_user_pool_domain.this.certificate_arn == "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000" && aws_acm_certificate_validation.this.certificate_arn == aws_acm_certificate.this.arn && length(aws_acm_certificate_validation.this.validation_record_fqdns) == 1
    error_message = "the domain must use the validated certificate"
  }

  assert {
    condition     = aws_route53_record.validation["sign-in.example.com"].name == "_abc.sign-in.example.com." && aws_route53_record.validation["sign-in.example.com"].type == "CNAME" && toset(aws_route53_record.validation["sign-in.example.com"].records) == toset(["_def.acm-validations.aws."])
    error_message = "the validation record must carry ACM's name, type and value"
  }

  assert {
    condition     = toset(keys(aws_route53_record.alias)) == toset(["A", "AAAA"]) && aws_route53_record.alias["A"].name == "sign-in.example.com" && aws_route53_record.alias["AAAA"].zone_id == "Z0123456789ABCDEFGHIJ"
    error_message = "A and AAAA alias records for domain_name"
  }

  assert {
    condition     = aws_route53_record.alias["A"].alias[0].name == "d111111abcdef8.cloudfront.net" && aws_route53_record.alias["A"].alias[0].zone_id == "Z2FDTNDATAQYW2"
    error_message = "aliases must point at the domain's CloudFront distribution"
  }

  assert {
    condition     = output.sign_in_domain == "sign-in.example.com"
    error_message = "sign_in_domain output"
  }
}

run "users_and_groups" {
  command = plan

  assert {
    condition     = length(aws_cognito_user.this) == 2 && aws_cognito_user.this["alice"].attributes["email"] == "alice@example.com" && aws_cognito_user.this["alice"].attributes["email_verified"] == "true"
    error_message = "two users with verified emails"
  }

  assert {
    condition     = toset(aws_cognito_user.this["bob"].desired_delivery_mediums) == toset(["EMAIL"])
    error_message = "Cognito must send the invitation by email"
  }

  assert {
    condition     = length(aws_cognito_user_group.this) == 1 && aws_cognito_user_group.this["guitar"].name == "guitar"
    error_message = "one group"
  }

  assert {
    condition     = length(aws_cognito_user_in_group.this) == 1 && aws_cognito_user_in_group.this["guitar/alice"].username == "alice" && aws_cognito_user_in_group.this["guitar/alice"].group_name == "guitar"
    error_message = "one membership"
  }

  assert {
    condition     = join(",", output.group_names) == "guitar"
    error_message = "group_names output"
  }

  assert {
    condition     = output.issuer == "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEfGhI"
    error_message = "issuer output"
  }
}

run "rejects_an_unknown_member" {
  command = plan

  variables {
    groups = { guitar = ["carol"] }
  }

  expect_failures = [var.groups]
}

run "rejects_duplicate_emails" {
  command = plan

  variables {
    users = {
      alice = { email = "same@example.com" }
      bob   = { email = "same@example.com" }
    }
  }

  expect_failures = [var.users]
}

run "rejects_no_users" {
  command = plan

  variables {
    users  = {}
    groups = {}
  }

  expect_failures = [var.users]
}

run "rejects_a_bad_user_name" {
  command = plan

  variables {
    users  = { "bad name" = { email = "a@example.com" } }
    groups = {}
  }

  expect_failures = [var.users]
}

run "refuses_other_regions" {
  command = plan

  providers = {
    aws = aws.wrong_region
  }

  expect_failures = [aws_cognito_user_pool.this, aws_acm_certificate.this]
}
