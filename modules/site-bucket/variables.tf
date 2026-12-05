variable "project" {
  description = "Project name in kebab-case. The bucket is named `<name_root>-<project>`."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.project))
    error_message = "project must be kebab-case: lowercase letters, digits and single hyphens (e.g. `internal`)."
  }
}

variable "name_root" {
  description = "Prefix of the bucket name, in kebab-case, for example `acme`: usually the organisation's name, so that the name is unique among all S3 buckets. The bucket is named `<name_root>-<project>`."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.name_root))
    error_message = "name_root must be kebab-case: lowercase letters, digits and single hyphens."
  }

  validation {
    condition     = length("${var.name_root}-${var.project}") <= 63
    error_message = "name_root and project are too long: `<name_root>-<project>` must fit S3's 63-character bucket name limit."
  }
}

variable "admin_principal_arns" {
  description = "Principals that may do anything with the bucket: read every object, write anywhere and change the bucket's configuration, for example the admin user and the role that applies this bucket. Each is an exact IAM user or role ARN, with no wildcards or policy variables. Being listed grants nothing by itself; the principal's own IAM policies still decide what it can do."
  type        = list(string)

  validation {
    condition     = length(var.admin_principal_arns) > 0
    error_message = "admin_principal_arns must list at least one principal; otherwise nobody could read the content or change the bucket policy."
  }

  validation {
    condition     = alltrue([for a in var.admin_principal_arns : can(regex("^arn:aws:iam::[0-9]{12}:(user|role)/[A-Za-z0-9+=,.@_/-]+$", a))])
    error_message = "each admin principal must be an exact IAM user or role ARN: pass IAM user or role ARNs (for an Identity Center session, the full role ARN with its path, arn:aws:iam::<account>:role/aws-reserved/sso.amazonaws.com/[<region>/]AWSReservedSSO_..., not the sts assumed-role ARN): aws:PrincipalArn holds the role ARN. No wildcards or policy variables (e.g. `arn:aws:iam::123456789012:user/admin`)."
  }

  validation {
    condition = alltrue([
      for a in var.admin_principal_arns :
      !can(regex(":role/(.*/)?AWSReservedSSO_", a)) || can(regex(":role/aws-reserved/sso\\.amazonaws\\.com/([a-z0-9-]+/)?AWSReservedSSO_", a))
    ])
    error_message = "each admin principal that is an Identity Center role must be the full role ARN with its path (arn:aws:iam::<account>:role/aws-reserved/sso.amazonaws.com/[<region>/]AWSReservedSSO_...): aws:PrincipalArn holds the path, and the comparison is literal, so a pathless ARN never matches."
  }
}

variable "writer_principal_arns" {
  description = "Principals that may write under `prod/`, typically the role the site's sync job assumes. Admins may write there too. Each is an exact IAM user or role ARN, with no wildcards or policy variables."
  type        = list(string)

  validation {
    condition     = length(var.writer_principal_arns) > 0
    error_message = "writer_principal_arns must list at least one principal, or nothing could publish the site."
  }

  validation {
    condition     = alltrue([for a in var.writer_principal_arns : can(regex("^arn:aws:iam::[0-9]{12}:(user|role)/[A-Za-z0-9+=,.@_/-]+$", a))])
    error_message = "each writer principal must be an exact IAM user or role ARN: pass IAM user or role ARNs (for an Identity Center session, the full role ARN with its path, arn:aws:iam::<account>:role/aws-reserved/sso.amazonaws.com/[<region>/]AWSReservedSSO_..., not the sts assumed-role ARN): aws:PrincipalArn holds the role ARN. No wildcards or policy variables (e.g. `arn:aws:iam::123456789012:role/acme-internal-sync`)."
  }

  validation {
    condition = alltrue([
      for a in var.writer_principal_arns :
      !can(regex(":role/(.*/)?AWSReservedSSO_", a)) || can(regex(":role/aws-reserved/sso\\.amazonaws\\.com/([a-z0-9-]+/)?AWSReservedSSO_", a))
    ])
    error_message = "each writer principal that is an Identity Center role must be the full role ARN with its path (arn:aws:iam::<account>:role/aws-reserved/sso.amazonaws.com/[<region>/]AWSReservedSSO_...): aws:PrincipalArn holds the path, and the comparison is literal, so a pathless ARN never matches."
  }
}

variable "reader_distribution_arns" {
  description = "ARNs of the CloudFront distributions that may read `prod/` (the site's distribution). Each looks like `arn:aws:cloudfront::<account id>:distribution/<id>`."
  type        = list(string)

  validation {
    condition     = length(var.reader_distribution_arns) > 0
    error_message = "reader_distribution_arns must list at least one distribution, or nobody could read the site."
  }

  validation {
    condition     = alltrue([for a in var.reader_distribution_arns : can(regex("^arn:aws:cloudfront::[0-9]{12}:distribution/[A-Z0-9]+$", a))])
    error_message = "every reader distribution must be an exact CloudFront distribution ARN without wildcards (e.g. `arn:aws:cloudfront::123456789012:distribution/E1234567890ABC`)."
  }
}

variable "publisher_reads_prod" {
  description = "Permit the configured writers to read existing content under prod/ when their IAM policies allow it, for publishers that verify object bytes."
  type        = bool
  default     = false
  nullable    = false
}
