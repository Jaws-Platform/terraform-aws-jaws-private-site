# The root module composes site-bucket, sign-in-function and distribution.
# Each submodule's own tests pin what it does with its inputs; these pin what
# the root gives each one. terraform test can't read a nested module's
# resources, only its outputs and the root's own locals and outputs, so the
# values one module takes from another are root locals, checked here.
#
# The mocks are the nested modules' resources, reached through the root's
# mock_provider defaults: one bucket, one distribution, one function.

mock_provider "aws" {
  override_during = plan

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  # site-bucket
  mock_resource "aws_s3_bucket" {
    defaults = {
      arn                         = "arn:aws:s3:::acme-internal"
      bucket_regional_domain_name = "acme-internal.s3.us-east-1.amazonaws.com"
    }
  }

  # sign-in-function
  mock_resource "aws_cognito_user_pool_client" {
    defaults = {
      id = "1example23456789"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/acme-internal-sign-in"
    }
  }

  mock_resource "aws_lambda_function" {
    defaults = {
      arn           = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in"
      qualified_arn = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"
      version       = "1"
    }
  }

  # distribution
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
}

mock_provider "archive" {
  override_during = plan

  mock_data "archive_file" {
    defaults = {
      output_path         = ".terraform/sign-in-function/acme-internal-sign-in.zip"
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

variables {
  name_root   = "acme"
  project     = "internal"
  domain_name = "internal.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"

  admin_principal_arns  = ["arn:aws:iam::123456789012:role/acme-internal-apply"]
  writer_principal_arns = ["arn:aws:iam::123456789012:role/acme-internal-sync"]

  user_pool = {
    id             = "us-east-1_AbCdEfGhI"
    issuer         = "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEfGhI"
    sign_in_domain = "sign-in.example.com"
  }
  group = "internal"

  mirrors = {
    paperwork = {
      bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
      folders                     = ["documents/formation/", "documents/compliance/"]
    }
  }
}

run "composes_one_site" {
  command = plan

  assert {
    condition     = local.bucket_readers == [module.distribution.distribution_arn] && module.distribution.distribution_arn == "arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"
    error_message = "the bucket's readers must be exactly the site's distribution"
  }

  assert {
    condition     = local.viewer_request_lambda_arn == module.sign_in_function.qualified_arn && module.sign_in_function.qualified_arn == "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"
    error_message = "the distribution must run the function's published version on viewer request"
  }

  assert {
    condition     = module.site_bucket.name == "acme-internal" && module.sign_in_function.function_name == "acme-internal-sign-in"
    error_message = "the bucket must be <name_root>-<project> and the function <name_root>-<project>-sign-in"
  }

  assert {
    condition = (
      jsondecode(module.sign_in_function.config).userPoolId == "us-east-1_AbCdEfGhI"
      && jsondecode(module.sign_in_function.config).issuer == "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEfGhI"
      && jsondecode(module.sign_in_function.config).signInDomain == "sign-in.example.com"
      && jsondecode(module.sign_in_function.config).siteDomain == "internal.example.com"
      && jsondecode(module.sign_in_function.config).group == "internal"
    )
    error_message = "the function must sign in against user_pool, for domain_name and group"
  }

  assert {
    condition = (
      output.bucket_name == "acme-internal"
      && output.distribution_id == "E1234567890ABC"
      && output.distribution_arn == "arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"
      && output.url == "https://internal.example.com"
      && output.client_id == "1example23456789"
      && output.function_qualified_arn == "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"
    )
    error_message = "the outputs must come from the bucket, the distribution and the function"
  }
}

run "one_map_feeds_both" {
  command = plan

  # Two mirrors, the folders out of order: both modules must get every folder.
  variables {
    mirrors = {
      paperwork = {
        bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
        folders                     = ["documents/formation/", "documents/compliance/"]
      }
      records = {
        bucket_regional_domain_name = "acme-records.s3.us-east-1.amazonaws.com"
        folders                     = ["minutes/"]
      }
    }
  }

  assert {
    condition = jsondecode(module.sign_in_function.config).mirrors == {
      paperwork = ["documents/formation/", "documents/compliance/"]
      records   = ["minutes/"]
    }
    error_message = "the function must serve exactly each mirror's folders, from mirrors"
  }

  assert {
    condition     = local.function_mirrors == tomap({ for key, mirror in var.mirrors : key => mirror.folders })
    error_message = "the function's mirrors must be mirrors' folders, nothing added or dropped"
  }

  assert {
    condition     = module.distribution.mirror_path_prefixes == tomap({ paperwork = "/files/paperwork/", records = "/files/records/" })
    error_message = "the distribution must route the same mirrors, each under /files/<key>/"
  }

  # The distribution routes /files/<key>/<folder>* for each folder it is
  # given. Built from the function's folders and the distribution's prefixes,
  # they are the patterns both sides must agree on.
  assert {
    condition = sort(flatten([
      for key, folders in jsondecode(module.sign_in_function.config).mirrors : [
        for folder in folders : "${module.distribution.mirror_path_prefixes[key]}${folder}*"
      ]
      ])) == tolist([
      "/files/paperwork/documents/compliance/*",
      "/files/paperwork/documents/formation/*",
      "/files/records/minutes/*",
    ])
    error_message = "the function's folders and the distribution's prefixes must give one behavior per granted folder"
  }

  assert {
    condition     = { for key, reader in output.mirror_readers : key => reader.prefixes } == { for key, folders in local.function_mirrors : key => folders }
    error_message = "each mirror's bucket must grant exactly the folders the function serves from it"
  }
}

run "mirror_readers_output" {
  command = plan

  assert {
    condition     = keys(output.mirror_readers) == tolist(["paperwork"])
    error_message = "mirror_readers must have one entry per mirror"
  }

  # Exactly an entry of jaws-foundation private-bucket's cloudfront_readers.
  assert {
    condition     = keys(output.mirror_readers["paperwork"]) == ["distribution_arn", "prefixes"]
    error_message = "each entry must hold distribution_arn and prefixes, and nothing else"
  }

  assert {
    condition     = output.mirror_readers["paperwork"].distribution_arn == "arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"
    error_message = "each entry's distribution_arn must be the site's distribution"
  }

  assert {
    condition     = output.mirror_readers["paperwork"].prefixes == tolist(["documents/formation/", "documents/compliance/"])
    error_message = "each entry's prefixes must be the mirror's granted folders"
  }
}

run "no_mirrors" {
  command = plan

  variables {
    mirrors = {}
  }

  assert {
    condition     = length(output.mirror_readers) == 0 && length(module.distribution.mirror_path_prefixes) == 0
    error_message = "with no mirrors, nothing is routed to one and no mirror needs a grant"
  }

  assert {
    condition     = jsondecode(module.sign_in_function.config).mirrors == {}
    error_message = "with no mirrors, the function serves every path from the site"
  }
}

# `<name_root>-<project>` fits site-bucket's 63 characters, but the function,
# its role and its client are `<name_root>-<project>-sign-in`, which Lambda and
# IAM cap at 64.
run "rejects_a_function_name_over_64_characters" {
  command = plan

  variables {
    name_root = "acme-holdings-international"
    project   = "internal-documents-portal-xyz"
  }

  expect_failures = [var.name_root]
}
