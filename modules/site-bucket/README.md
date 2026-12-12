# site-bucket

Part of [`Jaws-Platform/jaws-private-site/aws`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest) · [Terraform Registry](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/site-bucket) · [Source](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/site-bucket)

Creates the S3 bucket of a private site: `<name_root>-<project>`. The site is
served through CloudFront behind a sign-in, and the bucket holds sensitive
business content, so it is private and its reads are fenced to the site's
distribution(s) and to named admins. Writes to `prod/` are fenced to named
writers, typically the site's sync role. The module must be applied in
`us-east-1`, like the rest of the family; a precondition on the bucket says so.

## Usage

Use this source once the [family version is indexed](https://registry.opentofu.org/v1/modules/jaws-platform/jaws-private-site/aws/versions).
The basic example uses the local checkout.

```hcl
module "site_bucket" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws//modules/site-bucket"
  version = "0.3.1" # x-release-please-version

  name_root = "acme"
  project   = "internal"

  # The role that applies this bucket must be an admin, or it can't change the
  # bucket's policy again.
  admin_principal_arns = [
    "arn:aws:iam::123456789012:role/acme-internal-apply",
    "arn:aws:iam::123456789012:user/admin",
  ]
  writer_principal_arns    = ["arn:aws:iam::123456789012:role/acme-internal-sync"]
  reader_distribution_arns = ["arn:aws:cloudfront::123456789012:distribution/E1234567890ABC"]
}
```

## What it creates

- The bucket, with Block Public Access fully on, `BucketOwnerEnforced` object
  ownership, SSE-S3 encryption with a bucket key, and versioning.
- Lifecycle rules: noncurrent versions expire after 30 days, expired object
  delete markers (those with no versions left behind them) are removed, and
  incomplete multipart uploads are aborted after 7 days.
- A bucket policy, in this order:
  - `DenyInsecureTransport`: any request not over TLS.
  - `AllowDistributionsRead`: `cloudfront.amazonaws.com` may `s3:GetObject`
    under `prod/`, only when `AWS:SourceArn` is one of
    `reader_distribution_arns`.
  - `DenyReadsToOthers`: `s3:GetObject` and `s3:GetObjectVersion` on every
    object, denied to anyone who is neither an admin nor a listed
    distribution.
  - `DenyWritesOutsideProd`: only admins may write outside `prod/`.
  - `DenyWritesToProd`: only `writer_principal_arns` and admins may write
    `prod/`.
  - `DenyUnmanagedConfiguration`: only admins may change the bucket's
    configuration, including the policy itself.

The bucket is tagged `Component = "site-bucket"` and
`Name = "<name_root>-<project>"`. Its policy and settings are not taggable
resources. All other tags come from the caller's provider `default_tags`.

## Why reads are fenced here

A public site's bucket leaves reads to IAM, because its content is public
anyway. This one guards private content, and an `Allow` for CloudFront does
not stop another principal in the account from reading the bucket through its
own IAM permissions (for example `s3:*` on `*`). `DenyReadsToOthers` closes
that from the bucket's side: the bucket grants nothing to anyone but the
listed distributions, and it refrains from denying only admins and those
distributions, so a principal needs IAM's permission and must not be denied.
The fence denies `s3:GetObject` and `s3:GetObjectVersion`, which S3 requires
for reading an object's content, for `HEAD` (`HeadObject`) and for
`GetObjectAttributes`, so all three are fenced
([Required permissions for Amazon S3 API operations](https://docs.aws.amazon.com/AmazonS3/latest/userguide/using-with-s3-policy-actions.html)).
It doesn't cover an object's tags (`GetObjectTagging`,
`GetObjectVersionTagging`) or listing the bucket (`ListBucket`,
`ListBucketVersions`): a principal with those IAM permissions can still learn
keys, versions, sizes and tags, but not content.

The deny is skipped when either condition is false:

- `ArnNotEquals` on `aws:PrincipalArn` is false only for an admin, so an admin skips the deny.
- `ArnNotEqualsIfExists` on `aws:SourceArn` is false only when the key is
  present and is one of the distributions, so those distributions skip the deny. An IAM principal's request carries
  no `aws:SourceArn`, and `IfExists` makes a missing key count as a match, so
  the deny applies to it unless it is an admin. A CloudFront request carries
  the distribution's ARN, so the listed distributions pass and any other
  distribution is denied.

An admin is exempt from the denies, which grants nothing: its own IAM policies
still decide what it can do. The role that applies this bucket must be among
the admins, or it cannot change the policy again. Principals are IAM user or
role ARNs, never `sts` session ARNs: `aws:PrincipalArn` holds the role ARN. For
an Identity Center session that is the role ARN with its path, for example
`arn:aws:iam::123456789012:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_AdministratorAccess_abc123`;
the module refuses the pathless form, which would never match.

The bucket owner's root user can always change or delete the bucket policy, as
for any S3 bucket; the fences do not bind it.

## `prevent_destroy` is hard-coded

The bucket has `lifecycle { prevent_destroy = true }`, and it cannot be turned
off from outside. Without it, removing the site would destroy the bucket policy,
the public access block and the ownership controls first, then fail on
`BucketNotEmpty`, leaving private content without its fences. A plan that would
destroy the bucket fails instead.

To give a bucket up on purpose, do one of these:

- Take the whole module out of state, so that Terraform stops managing the
  bucket and its fences together, then empty and delete the bucket by hand:

  ```sh
  terraform state rm 'module.site_bucket'
  ```

- Or empty the bucket first, every version included. With nothing left to
  protect, take only the bucket out of state
  (`terraform state rm 'module.site_bucket.aws_s3_bucket.this'`), let the apply
  remove its policy and settings, and delete the empty bucket by hand.

Never take the bucket alone out of state while it holds content: the next apply
would destroy its policy, public access block and ownership controls and leave
the content without its fences, which is what `prevent_destroy` is there to
stop.

## The policy's size

S3 caps a bucket policy at 20 KB. The module checks the encoded policy with a
precondition on `aws_s3_bucket_policy`, and the plan fails with a message if
too many principals push it over.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.11 |
| aws | ~> 6.0 |

## Providers

| Name | Version |
| ---- | ------- |
| aws | ~> 6.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_s3_bucket.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket) | resource |
| [aws_s3_bucket_lifecycle_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_lifecycle_configuration) | resource |
| [aws_s3_bucket_ownership_controls.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_ownership_controls) | resource |
| [aws_s3_bucket_policy.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_policy) | resource |
| [aws_s3_bucket_public_access_block.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_public_access_block) | resource |
| [aws_s3_bucket_server_side_encryption_configuration.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_server_side_encryption_configuration) | resource |
| [aws_s3_bucket_versioning.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/s3_bucket_versioning) | resource |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| admin\_principal\_arns | Principals that may do anything with the bucket: read every object, write anywhere and change the bucket's configuration, for example the admin user and the role that applies this bucket. Each is an exact IAM user or role ARN, with no wildcards or policy variables. Being listed grants nothing by itself; the principal's own IAM policies still decide what it can do. | `list(string)` | n/a | yes |
| name\_root | Prefix of the bucket name, in kebab-case, for example `acme`: usually the organisation's name, so that the name is unique among all S3 buckets. The bucket is named `<name_root>-<project>`. | `string` | n/a | yes |
| project | Project name in kebab-case. The bucket is named `<name_root>-<project>`. | `string` | n/a | yes |
| reader\_distribution\_arns | ARNs of the CloudFront distributions that may read `prod/` (the site's distribution). Each looks like `arn:aws:cloudfront::<account id>:distribution/<id>`. | `list(string)` | n/a | yes |
| writer\_principal\_arns | Principals that may write under `prod/`, typically the role the site's sync job assumes. Admins may write there too. Each is an exact IAM user or role ARN, with no wildcards or policy variables. | `list(string)` | n/a | yes |
| publisher\_reads\_prod | Permit the configured writers to read existing content under prod/ when their IAM policies allow it, for publishers that verify object bytes. | `bool` | `false` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| arn | Bucket ARN. |
| name | Bucket name (`<name_root>-<project>`). |
| policy | The bucket policy's JSON, as the bucket is given it: who may read, write and change the bucket. A configuration that composes this module can check its wiring against it. |
| regional\_domain\_name | Regional bucket domain name, to be used as a CloudFront origin (`<bucket>.s3.us-east-1.amazonaws.com`). |
<!-- END_TF_DOCS -->
