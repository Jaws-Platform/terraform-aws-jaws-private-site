mock_provider "aws" {
  override_during = plan

  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_resource "aws_s3_bucket" {
    defaults = {
      arn = "arn:aws:s3:::acme-internal"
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
  name_root                = "acme"
  project                  = "internal"
  admin_principal_arns     = ["arn:aws:iam::123456789012:user/admin"]
  writer_principal_arns    = ["arn:aws:iam::123456789012:role/acme-internal-sync"]
  reader_distribution_arns = ["arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"]
}

run "bucket_name_and_tags" {
  command = plan

  assert {
    condition     = aws_s3_bucket.this.bucket == "acme-internal"
    error_message = "bucket must be named <name_root>-<project>"
  }

  assert {
    condition     = aws_s3_bucket.this.tags["Component"] == "site-bucket"
    error_message = "bucket must carry Component = site-bucket"
  }

  assert {
    condition     = output.name == "acme-internal"
    error_message = "name output must be the bucket name"
  }
}

run "hardening" {
  command = plan

  assert {
    condition = (
      aws_s3_bucket_public_access_block.this.block_public_acls &&
      aws_s3_bucket_public_access_block.this.block_public_policy &&
      aws_s3_bucket_public_access_block.this.ignore_public_acls &&
      aws_s3_bucket_public_access_block.this.restrict_public_buckets
    )
    error_message = "all four Block Public Access settings must be on"
  }

  assert {
    condition     = one(aws_s3_bucket_ownership_controls.this.rule).object_ownership == "BucketOwnerEnforced"
    error_message = "object ownership must be BucketOwnerEnforced"
  }

  assert {
    condition     = one(one(aws_s3_bucket_server_side_encryption_configuration.this.rule).apply_server_side_encryption_by_default).sse_algorithm == "AES256"
    error_message = "encryption must be SSE-S3 (AES256)"
  }

  assert {
    condition     = one(aws_s3_bucket_server_side_encryption_configuration.this.rule).bucket_key_enabled == true
    error_message = "the bucket key must be enabled"
  }

  assert {
    condition     = one(aws_s3_bucket_versioning.this.versioning_configuration).status == "Enabled"
    error_message = "versioning must be enabled"
  }

  assert {
    condition = anytrue([
      for r in aws_s3_bucket_lifecycle_configuration.this.rule :
      r.id == "expire-noncurrent-versions" && r.status == "Enabled" && one(r.noncurrent_version_expiration).noncurrent_days == 30
    ])
    error_message = "noncurrent versions must expire after 30 days"
  }
}

run "policy" {
  command = plan

  assert {
    condition = [for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement : s.Sid] == [
      "DenyInsecureTransport",
      "AllowDistributionsRead",
      "DenyReadsToOthers",
      "DenyWritesOutsideProd",
      "DenyWritesToProd",
      "DenyUnmanagedConfiguration",
    ]
    error_message = "the policy must hold exactly the documented statements, in order"
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement :
      s.Sid == "DenyInsecureTransport" && s.Effect == "Deny" && s.Principal == "*" && s.Action == "s3:*"
      && s.Condition.Bool["aws:SecureTransport"] == "false"
      && contains(s.Resource, "arn:aws:s3:::acme-internal") && contains(s.Resource, "arn:aws:s3:::acme-internal/*")
    ])
    error_message = "policy must deny every non-TLS request on the bucket and its objects"
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement :
      s.Sid == "AllowDistributionsRead" && s.Effect == "Allow"
      && jsonencode(s.Principal) == jsonencode({ Service = "cloudfront.amazonaws.com" })
      && s.Action == "s3:GetObject"
      && s.Resource == "arn:aws:s3:::acme-internal/prod/*"
      && jsonencode(s.Condition) == jsonencode({ StringEquals = { "AWS:SourceArn" = var.reader_distribution_arns } })
    ])
    error_message = "only the listed distributions may read prod/ through the CloudFront service principal"
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement :
      s.Sid == "DenyReadsToOthers" && s.Effect == "Deny" && s.Principal == "*"
      && jsonencode(s.Action) == jsonencode(["s3:GetObject", "s3:GetObjectVersion"])
      && s.Resource == "arn:aws:s3:::acme-internal/*"
      && jsonencode(s.Condition) == jsonencode({
        ArnNotEquals         = { "aws:PrincipalArn" = var.admin_principal_arns }
        ArnNotEqualsIfExists = { "aws:SourceArn" = var.reader_distribution_arns }
      })
    ])
    error_message = "reads must be denied to everyone but admins and the listed distributions"
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement :
      s.Sid == "DenyWritesOutsideProd" && s.Effect == "Deny" && s.Principal == "*"
      && jsonencode(s.NotResource) == jsonencode(["arn:aws:s3:::acme-internal/prod/*"])
      && contains(s.Action, "s3:ReplicateObject")
      && jsonencode(s.Condition.ArnNotEquals["aws:PrincipalArn"]) == jsonencode(var.admin_principal_arns)
    ])
    error_message = "outside prod/ only admins may write"
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement :
      s.Sid == "DenyWritesToProd" && s.Effect == "Deny" && s.Principal == "*"
      && s.Resource == "arn:aws:s3:::acme-internal/prod/*"
      && jsonencode(s.Condition.ArnNotEquals["aws:PrincipalArn"]) == jsonencode([
        "arn:aws:iam::123456789012:role/acme-internal-sync",
        "arn:aws:iam::123456789012:user/admin",
      ])
    ])
    error_message = "only the writers and admins may write prod/"
  }

  assert {
    condition = anytrue([
      for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement :
      s.Sid == "DenyUnmanagedConfiguration" && s.Effect == "Deny" && s.Resource == "arn:aws:s3:::acme-internal"
      && contains(s.Action, "s3:PutBucket*") && contains(s.Action, "s3:DeleteBucket*")
      && jsonencode(s.Condition.ArnNotEquals["aws:PrincipalArn"]) == jsonencode(var.admin_principal_arns)
    ])
    error_message = "only admins may change bucket configuration, including the policy"
  }

  assert {
    condition     = aws_s3_bucket_policy.this.policy == jsonencode(local.bucket_policy)
    error_message = "the policy must be the jsonencoded local"
  }
}

run "reads_are_fenced" {
  command = plan

  assert {
    condition     = length([for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement : s if s.Sid == "DenyReadsToOthers"]) == 1
    error_message = "DenyReadsToOthers must exist"
  }

  assert {
    condition = alltrue([
      for s in jsondecode(aws_s3_bucket_policy.this.policy).Statement :
      jsonencode(s.Principal) == jsonencode({ Service = "cloudfront.amazonaws.com" })
      if s.Effect == "Allow"
    ])
    error_message = "no Allow may name a principal other than the CloudFront service"
  }
}

run "rejects_no_admins" {
  command = plan

  variables {
    admin_principal_arns = []
  }

  expect_failures = [var.admin_principal_arns]
}

run "rejects_no_writers" {
  command = plan

  variables {
    writer_principal_arns = []
  }

  expect_failures = [var.writer_principal_arns]
}

run "rejects_no_readers" {
  command = plan

  variables {
    reader_distribution_arns = []
  }

  expect_failures = [var.reader_distribution_arns]
}

run "rejects_a_wildcard_principal" {
  command = plan

  variables {
    writer_principal_arns = ["arn:aws:iam::123456789012:role/*"]
  }

  expect_failures = [var.writer_principal_arns]
}

run "rejects_a_wildcard_admin" {
  command = plan

  variables {
    admin_principal_arns = ["arn:aws:iam::123456789012:role/*"]
  }

  expect_failures = [var.admin_principal_arns]
}

run "rejects_a_policy_variable" {
  command = plan

  variables {
    admin_principal_arns = ["arn:aws:iam::123456789012:user/$${aws:username}"]
  }

  expect_failures = [var.admin_principal_arns]
}

run "rejects_an_sts_session_arn" {
  command = plan

  variables {
    admin_principal_arns = ["arn:aws:sts::123456789012:assumed-role/admin/session"]
  }

  expect_failures = [var.admin_principal_arns]
}

run "rejects_a_wildcard_distribution" {
  command = plan

  variables {
    reader_distribution_arns = ["arn:aws:cloudfront::123456789012:distribution/*"]
  }

  expect_failures = [var.reader_distribution_arns]
}

run "refuses_other_regions" {
  command = plan

  providers = {
    aws = aws.wrong_region
  }

  expect_failures = [aws_s3_bucket.this]
}
