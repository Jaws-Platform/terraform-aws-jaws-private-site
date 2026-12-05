data "aws_region" "current" {}

locals {
  component   = "site-bucket"
  bucket_name = "${var.name_root}-${var.project}"

  region_ok      = data.aws_region.current.region == "us-east-1"
  region_message = "site-bucket must be deployed in us-east-1 (the family's distribution, certificate and edge function live there); the current region is ${data.aws_region.current.region}."
}

resource "aws_s3_bucket" "this" {
  bucket = local.bucket_name

  tags = {
    Name      = local.bucket_name
    Component = local.component
  }

  lifecycle {
    # Hard-coded, as foundation's private-bucket: destroying the site must
    # not strip the bucket's fences and then fail on BucketNotEmpty.
    prevent_destroy = true

    precondition {
      condition     = local.region_ok
      error_message = local.region_message
    }
  }
}

resource "aws_s3_bucket_public_access_block" "this" {
  bucket = aws_s3_bucket.this.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  rule {
    bucket_key_enabled = true

    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = aws_s3_bucket.this.id

  # Lifecycle rules require versioning to exist first.
  depends_on = [aws_s3_bucket_versioning.this]

  rule {
    id     = "expire-noncurrent-versions"
    status = "Enabled"

    filter {}

    noncurrent_version_expiration {
      noncurrent_days = 30
    }

    expiration {
      expired_object_delete_marker = true
    }
  }

  rule {
    id     = "abort-incomplete-multipart-uploads"
    status = "Enabled"

    filter {}

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }
}

# The policy is built with jsonencode() rather than aws_iam_policy_document so
# that its content is known at plan time and checkable with mocked providers.
locals {
  bucket_arn = aws_s3_bucket.this.arn

  write_actions = [
    "s3:PutObject*",
    "s3:DeleteObject*",
    "s3:RestoreObject",
    "s3:AbortMultipartUpload",
    "s3:ReplicateObject",
    "s3:ReplicateDelete",
    "s3:ReplicateTags",
    "s3:ObjectOwnerOverrideToBucketOwner",
    "s3:ReplicateObjectAnnotation",
    "s3:UpdateObjectEncryption",
  ]

  # Bucket configuration, including the bucket policy itself. Without this,
  # any principal with s3:* could replace the policy and undo the rest.
  configuration_actions = [
    "s3:PutBucket*",
    "s3:DeleteBucket*",
    "s3:PutAccelerateConfiguration",
    "s3:PutAnalyticsConfiguration",
    "s3:PutEncryptionConfiguration",
    "s3:PutIntelligentTieringConfiguration",
    "s3:PutInventoryConfiguration",
    "s3:PutLifecycleConfiguration",
    "s3:PutMetricsConfiguration",
    "s3:PutReplicationConfiguration",
    "s3:CreateBucketMetadata*",
    "s3:UpdateBucketMetadata*",
    "s3:TagResource",
    "s3:UntagResource",
  ]

  bucket_policy = {
    Version = "2012-10-17"
    Statement = [for statement in [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          local.bucket_arn,
          "${local.bucket_arn}/*",
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
      {
        Sid    = "AllowDistributionsRead"
        Effect = "Allow"
        Principal = {
          Service = "cloudfront.amazonaws.com"
        }
        Action   = "s3:GetObject"
        Resource = "${local.bucket_arn}/prod/*"
        Condition = {
          StringEquals = {
            "AWS:SourceArn" = var.reader_distribution_arns
          }
        }
      },
      # Reads are fenced because the content is private. A request through
      # CloudFront carries aws:SourceArn, so the distributions pass; an IAM
      # principal's request carries none, and ArnNotEqualsIfExists is then true,
      # so the deny applies unless the principal is an admin or, under prod/
      # only when enabled, a publisher with its own IAM read grant.
      {
        Sid       = "DenyReadsToOthers"
        Effect    = "Deny"
        Principal = "*"
        Action    = ["s3:GetObject", "s3:GetObjectVersion"]
        Resource  = var.publisher_reads_prod ? "${local.bucket_arn}/prod/*" : "${local.bucket_arn}/*"
        Condition = {
          ArnNotEquals = {
            "aws:PrincipalArn" = var.publisher_reads_prod ? distinct(concat(var.admin_principal_arns, var.writer_principal_arns)) : var.admin_principal_arns
          }
          ArnNotEqualsIfExists = {
            "aws:SourceArn" = var.reader_distribution_arns
          }
        }
      },
      {
        Sid         = "DenyReadsOutsideProd"
        Effect      = "Deny"
        Principal   = "*"
        Action      = ["s3:GetObject", "s3:GetObjectVersion"]
        NotResource = ["${local.bucket_arn}/prod/*"]
        Condition = {
          ArnNotEquals = {
            "aws:PrincipalArn" = var.admin_principal_arns
          }
          ArnNotEqualsIfExists = {
            "aws:SourceArn" = var.reader_distribution_arns
          }
        }
      },
      {
        Sid         = "DenyWritesOutsideProd"
        Effect      = "Deny"
        Principal   = "*"
        Action      = local.write_actions
        NotResource = ["${local.bucket_arn}/prod/*"]
        Condition = {
          ArnNotEquals = {
            "aws:PrincipalArn" = var.admin_principal_arns
          }
        }
      },
      {
        Sid       = "DenyWritesToProd"
        Effect    = "Deny"
        Principal = "*"
        Action    = local.write_actions
        Resource  = "${local.bucket_arn}/prod/*"
        Condition = {
          ArnNotEquals = {
            "aws:PrincipalArn" = distinct(concat(var.writer_principal_arns, var.admin_principal_arns))
          }
        }
      },
      {
        Sid       = "DenyUnmanagedConfiguration"
        Effect    = "Deny"
        Principal = "*"
        Action    = local.configuration_actions
        Resource  = local.bucket_arn
        Condition = {
          ArnNotEquals = {
            "aws:PrincipalArn" = var.admin_principal_arns
          }
        }
      },
    ] : statement if statement.Sid != "DenyReadsOutsideProd" || var.publisher_reads_prod]
  }
}

resource "aws_s3_bucket_policy" "this" {
  bucket = aws_s3_bucket.this.id
  policy = jsonencode(local.bucket_policy)

  depends_on = [
    aws_s3_bucket_public_access_block.this,
    aws_s3_bucket_ownership_controls.this,
    aws_s3_bucket_server_side_encryption_configuration.this,
    aws_s3_bucket_versioning.this,
    aws_s3_bucket_lifecycle_configuration.this,
  ]

  lifecycle {
    precondition {
      condition     = length(jsonencode(local.bucket_policy)) <= 20480
      error_message = "the bucket policy exceeds S3's 20 KB limit; use fewer principals."
    }
  }
}
