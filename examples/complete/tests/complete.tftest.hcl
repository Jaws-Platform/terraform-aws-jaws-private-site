# Exercise a real caller of both entry points with no cloud credentials.
mock_provider "aws" {
  mock_data "aws_region" {
    defaults = { region = "us-east-1" }
  }
  mock_data "aws_caller_identity" {
    defaults = { account_id = "123456789012" }
  }
  mock_resource "aws_cognito_user_pool" {
    defaults = { id = "us-east-1_AbCdEfGhI" }
  }
  mock_resource "aws_cloudfront_distribution" {
    defaults = {
      arn = "arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"
      id  = "E1234567890ABC"
    }
  }
  mock_resource "aws_lambda_function" {
    defaults = {
      qualified_arn = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"
    }
  }
  mock_resource "aws_iam_role" {
    defaults = { arn = "arn:aws:iam::123456789012:role/acme-internal-sign-in" }
  }
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn                         = "arn:aws:s3:::acme-internal"
      bucket_regional_domain_name = "acme-internal.s3.us-east-1.amazonaws.com"
    }
  }
}

mock_provider "archive" {}

override_resource {
  target = module.user_pool.aws_acm_certificate.this
  values = {
    arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000000"
    domain_validation_options = [{
      domain_name           = "sign-in.example.com"
      resource_record_name  = "_abc.sign-in.example.com."
      resource_record_type  = "CNAME"
      resource_record_value = "_def.acm-validations.aws."
    }]
  }
}

override_resource {
  target = module.private_site.module.distribution.aws_acm_certificate.this
  values = {
    arn = "arn:aws:acm:us-east-1:123456789012:certificate/00000000-0000-0000-0000-000000000001"
    domain_validation_options = [{
      domain_name           = "internal.example.com"
      resource_record_name  = "_abc.internal.example.com."
      resource_record_type  = "CNAME"
      resource_record_value = "_def.acm-validations.aws."
    }]
  }
}

run "shared_pool_and_private_site" {
  command = plan

  assert {
    condition = (
      module.user_pool.group_names == tolist(["internal"]) &&
      module.user_pool.sign_in_domain == "sign-in.example.com" &&
      output.url == "https://internal.example.com" &&
      output.bucket_name == "acme-internal" &&
      output.distribution_id == "E1234567890ABC" &&
      module.private_site.function_qualified_arn == "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"
    )
    error_message = "The site must use its published function and the platform must provide its sign-in group."
  }

  assert {
    condition = (
      output.paperwork_reader.distribution_arn == "arn:aws:cloudfront::123456789012:distribution/E1234567890ABC" &&
      sort(output.paperwork_reader.prefixes) == tolist(["documents/compliance/", "documents/formation/"])
    )
    error_message = "Only this distribution and the two declared folders belong in the mirror grant."
  }
}
