[![Jaws: one platform for every project on AWS](https://raw.githubusercontent.com/Jaws-Platform/jaws-branding/main/assets/banner/jaws-readme-banner.png)](https://github.com/Jaws-Platform)

# terraform-aws-jaws-private-site

[![Terraform Registry](https://img.shields.io/badge/dynamic/json?url=https%3A%2F%2Fregistry.terraform.io%2Fv1%2Fmodules%2FJaws-Platform%2Fjaws-private-site%2Faws&query=%24.version&prefix=v&label=registry&logo=terraform&color=7B42BC)](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest)
[![GitHub release](https://img.shields.io/github/v/release/Jaws-Platform/terraform-aws-jaws-private-site?label=release)](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/releases/latest)
[![CI](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/actions/workflows/ci.yml/badge.svg?event=pull_request)](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/LICENSE)

A private static site on AWS, behind a sign-in. Every request to the site's
domain, whether for a page, an asset or a document, is checked at the edge by a
Lambda@Edge function before anything is served. A request without a valid
session is sent to a Cognito sign-in that requires MFA. Folders of other private
buckets can be served beside the site, read where they live, a folder at a time.

It is one of the [Jaws](https://github.com/Jaws-Platform/jaws) module families,
and has no dependency on Jaws: everything is a plain input.

## What it creates

```text
 viewer                    CloudFront                         origins (private, via OAC)
                          ┌───────────────────────────┐
 https://internal.        │ every behavior:           │       ┌─────────────────────────┐
   example.com ─────────► │  viewer-request           │ ────► │ site bucket   prod/     │
                          │  Lambda@Edge sign-in check│       └─────────────────────────┘
                          │                           │       ┌─────────────────────────┐
 /files/<mirror>/<folder> │  granted folders only ────┼─────► │ another bucket <folder>/│
                          └─────────────┬─────────────┘       └─────────────────────────┘
                                        │ no session
                                        ▼
                          Cognito managed login (MFA)
```

## Modules

| Module | What it is |
| --- | --- |
| [`site-bucket`](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/site-bucket) | The site's bucket. Only its distribution and the named admins read objects; only the named writers write `prod/`. |
| [`distribution`](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/distribution) | The certificate, the CloudFront distribution with the sign-in function on every behavior, other buckets' folders as extra origins, private response headers, and the DNS records. |
| [`user-pool`](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/user-pool) | The Cognito user pool shared by every private site: admin-created users only, MFA required (an authenticator app), a custom sign-in domain, and groups. |
| [`sign-in-function`](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/sign-in-function) | One site's Lambda@Edge sign-in function, its role and its Cognito app client. |

See the
[CHANGELOG](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/CHANGELOG.md)
for what each release holds.

## The root module: one private site

The root module is one private site. It composes three of the modules and
takes the user pool as an input, because one pool serves every site: build it
once with `user-pool`, with a group for each site.

- **`site-bucket`**, `<name_root>-<project>`. Its policy names this site's
  distribution as the only reader of `prod/`, besides `admin_principal_arns`,
  and lets only `writer_principal_arns` and the admins write `prod/`.
- **`sign-in-function`**, `<name_root>-<project>-sign-in`: the Lambda@Edge
  function, its role and its app client in `user_pool`. It lets in only members
  of `group`.
- **`distribution`**, for `domain_name` in `zone_id`. It serves the bucket's
  `prod/` and each mirror's granted folders, and runs the function's published
  version on viewer request on every behavior.

The bucket and the distribution need each other without forming a cycle. The
distribution takes the bucket's name and domain, and the bucket's policy takes
the distribution's ARN. OpenTofu links a module's inputs and outputs one by
one, so the bucket comes first, then the distribution, then the bucket's
policy.

**One `mirrors` map feeds both sides.** The distribution routes
`/files/<key>/<folder>*` to each mirror's bucket. The function strips
`/files/<key>` only under those same folders. `mirror_readers` hands each
mirror's bucket the same folders to grant. The three can't disagree: the
module's tests check that the distribution's `mirror_path_patterns`, the
patterns built from the function's configured folders, and those built from
`mirror_readers`' prefixes are the same list. The rules for keys and folders are
[`distribution`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/distribution)'s.

## Usage

The OpenTofu Registry address below works once the exact release is
[indexed](https://registry.opentofu.org/v1/modules/jaws-platform/jaws-private-site/aws/versions).
Until then, run the [complete example](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/examples/complete)
from a reviewed checkout. Keep the existing
`Jaws-Platform/jaws-private-site/aws` pins for Terraform callers. Terraform
1.14.7 could not download a control module from the OpenTofu Registry.
Run the registry examples below with OpenTofu.

The root and all four submodules share one release. To call a building block
directly, append `//modules/<name>` to the root source and use the same
version. Keep existing module labels and instance keys when changing sources.
CI uses OpenTofu 1.13.11. The caller chooses its providers and backend.

```hcl
provider "aws" {
  region = "us-east-1" # the only supported region
}

module "user_pool" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws//modules/user-pool"
  version = "0.3.1" # x-release-please-version

  name        = "acme-sign-in"
  domain_name = "sign-in.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"

  users  = { alice = { email = "user@example.com" } }
  groups = { internal = ["alice"] }
}

module "private_site" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws"
  version = "0.3.1" # x-release-please-version

  name_root   = "acme"
  project     = "internal"
  domain_name = "internal.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"

  # The role that applies this module must be among the admins.
  admin_principal_arns  = ["arn:aws:iam::123456789012:role/acme-platform-apply"]
  writer_principal_arns = ["arn:aws:iam::123456789012:role/acme-internal-sync"]

  user_pool = {
    id             = module.user_pool.user_pool_id
    issuer         = module.user_pool.issuer
    sign_in_domain = module.user_pool.sign_in_domain
  }
  group = "internal"

  mirrors = {
    paperwork = {
      bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
      folders                     = ["documents/formation/", "documents/compliance/"]
    }
  }
}
```

[`examples/complete`](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/examples/complete)
is the same, as a configuration that validates.

## What the caller must do

- **Grant the distribution on each mirror's bucket.** This module can't change
  the policy of a bucket it doesn't own. Each entry of `mirror_readers` is
  exactly one element of jaws-foundation
  [`private-bucket`](https://registry.terraform.io/modules/Jaws-Platform/jaws-foundation/aws/latest/submodules/private-bucket)'s
  `cloudfront_readers`, so on the mirror's own bucket:

  ```hcl
  cloudfront_readers = [module.private_site.mirror_readers["paperwork"]]
  ```

  That grants CloudFront `s3:GetObject` under the folders and `s3:ListBucket`
  within them, only for this distribution. `private-bucket` refuses
  `cloudfront_readers` together with `access`, so a mirror bucket that uses
  `access` can't take this grant yet. Until it is granted, a signed-in
  viewer gets S3's `403` on every mirror path. A bucket managed some other way
  needs the same statements, as
  [`distribution`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/distribution)
  describes. The mirror's bucket must use SSE-S3, which an origin access control
  reads with no key policy.
- **Use jaws-foundation 0.6.0 or later** for the mirrors' buckets:
  `private-bucket` gained `cloudfront_readers` in 0.6.0.
- **List the role that applies this module among `admin_principal_arns`.** The
  bucket's policy denies every other principal any change to the bucket's
  configuration, the policy included. A role that isn't listed creates the
  policy once and can't change it again. Give the IAM role's ARN, never an
  `sts` session ARN, and for an Identity Center role, its full ARN with the
  path.
- **Give the writers their IAM permissions.** Being in `writer_principal_arns`
  only exempts a principal from the bucket policy's write denies; it grants
  nothing. The site's sync role still needs, in IAM, `s3:PutObject` and
  `s3:DeleteObject` on `<bucket>/prod/*`, `s3:ListBucket` on the bucket under
  `prod/`, `cloudfront:ListDistributions`, and `cloudfront:CreateInvalidation`
  on the distribution (`distribution_arn`). jaws-ci's `private-site/deploy`
  policy grants exactly these.
- **Plan and apply in one job.** `archive_file` writes the function's zip when
  OpenTofu reads it, to
  `.terraform/sign-in-function/<name_root>-<project>-sign-in.zip` under the
  directory OpenTofu runs in (`path.root`, your configuration's directory, not
  this module's), and the apply uploads it from there. That is during
  plan whenever every input is known, so on every plan after the first (the
  first doesn't know the app client's ID yet). A plan saved by one CI job and
  applied by another, on a fresh checkout, has no zip to upload.
- **Configure the AWS provider in `us-east-1`.** Every module has a
  precondition that fails the plan in any other region.
- **Give the zone's apex an A record before the first apply.** Cognito creates
  the custom sign-in domain, for example `sign-in.example.com`, only when its
  parent domain, `example.com`, resolves. Any address will do, a placeholder
  included. See
  [`user-pool`'s notes](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/user-pool#notes).
- **Put the site's users in `group`**, through `user-pool`'s `groups`. A user
  with a valid sign-in who isn't in the group is refused.

## No error page

The distribution has no custom error page, and the site's `/404.html`, if it
has one, is not used. CloudFront fetches a custom error page without running
the viewer-request function, so the page would be served without a sign-in. A
missing object returns S3's own error: `403 AccessDenied` from the site's
bucket, which the distribution may not list, and on a mirror's path
`403 AccessDenied` or `404 NoSuchKey`, depending on whether S3 counts the
folder-scoped list grant. Either way it is never a page and never content. A
site that wants a friendly not-found page renders it in its own pages,
client-side.

The paths `/files/<key>/<folder>…` of the granted folders belong to the
mirrors. Keep the site's own files out of them.

## Giving a site up

Removing the module plans to destroy everything it made, and that plan fails on
the bucket:

- The bucket has a hard-coded `prevent_destroy`. Either take the whole
  `site-bucket` out of state
  (`terraform state rm 'module.private_site.module.site_bucket'`), then empty
  and delete the bucket by hand; or empty the bucket first, of every version
  and delete marker, so that losing its policy exposes nothing, take only the
  bucket out of state, let the apply remove the rest, and delete the empty
  bucket by hand. Empty and delete it as one of the admins, or as the account's
  root user: the bucket's policy denies deleting objects, and the bucket, to
  everyone else. See
  [`site-bucket`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/site-bucket).
- Lambda deletes the function only after CloudFront has deleted its replicas,
  typically a few hours after the distribution is gone. The first apply fails
  on it, and a later one finishes. See
  [`sign-in-function`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/sign-in-function).

## Contributing

See [CONTRIBUTING.md](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/CONTRIBUTING.md).
Coding agents start with [AGENTS.md](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/AGENTS.md).

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.11 |
| archive | ~> 2.0 |
| aws | ~> 6.0 |

## Providers

No providers.

## Modules

| Name | Source | Version |
| ---- | ------ | ------- |
| distribution | ./modules/distribution | n/a |
| sign\_in\_function | ./modules/sign-in-function | n/a |
| site\_bucket | ./modules/site-bucket | n/a |

## Resources

No resources.

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| admin\_principal\_arns | Principals that may do anything with the site's bucket: read every object, write anywhere and change the bucket's configuration. **The role that applies this module must be one of them**, or it can't change the bucket's policy again. Exact IAM user or role ARNs (see `site-bucket`). | `list(string)` | n/a | yes |
| domain\_name | FQDN the site is served on, for example `internal.example.com`. It gets an ACM certificate and alias records, and the app client's callback is `https://<domain_name>/_auth/callback`. It can't be the user pool's sign-in domain. | `string` | n/a | yes |
| group | The user pool group whose members may read the site, in kebab-case: one of `user-pool`'s `group_names`. A user outside it is refused even with a valid sign-in. | `string` | n/a | yes |
| name\_root | Prefix of every name, in kebab-case, for example `acme`: usually the organisation's name, so that the bucket's name is unique among all S3 buckets. The bucket is `<name_root>-<project>`, and the function, its role and its app client are `<name_root>-<project>-sign-in`. | `string` | n/a | yes |
| project | Project name in kebab-case, for example `internal`. The bucket is `<name_root>-<project>`. | `string` | n/a | yes |
| user\_pool | The Cognito user pool the site signs in against, in `us-east-1`: the `user_pool_id`, `issuer` and `sign_in_domain` outputs of `user-pool`. | <pre>object({<br/>    id             = string<br/>    issuer         = string<br/>    sign_in_domain = string<br/>  })</pre> | n/a | yes |
| writer\_principal\_arns | Principals that may write the site under `prod/`, typically the role the site's sync job assumes. Exact IAM user or role ARNs (see `site-bucket`). | `list(string)` | n/a | yes |
| zone\_id | Route 53 hosted zone ID that contains `domain_name`: the certificate's validation record and the site's alias records are created in it. | `string` | n/a | yes |
| id\_token\_minutes | How long an ID token (and an access token) lasts, in minutes: 5 to 1440, and at most `refresh_token_hours` × 60. A user removed from the pool or the group keeps access until theirs expires. | `number` | `60` | no |
| mirrors | Other private buckets whose granted folders the site serves, keyed by the mirror's project key (kebab-case). Each folder is a key prefix ending in `/`, for example `documents/formation/`, served at `/files/<key>/<folder>`. The same map feeds the distribution's routes and the sign-in function's configuration, so the two always agree. Each mirror's bucket must grant the distribution those folders: see the `mirror_readers` output. The rules for keys and folders are `distribution`'s, and each `<name_root>-<project>/files/<key>` must fit in 64 characters, the name of the mirror's origin access control. | <pre>map(object({<br/>    bucket_regional_domain_name = string<br/>    folders                     = list(string)<br/>  }))</pre> | `{}` | no |
| publisher\_reads\_prod | Permit the configured writers to read existing content under prod/ when their IAM policies allow it, for publishers that verify object bytes. | `bool` | `false` | no |
| refresh\_token\_hours | How long a refresh token lasts, in hours: 1 to 87600. The session cookies last 12 hours whatever this is. | `number` | `12` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| bucket\_name | Name of the site's bucket, `<name_root>-<project>`. The site's sync job writes under its `prod/`. |
| client\_id | ID of the site's Cognito app client (public, authorization code grant with PKCE). |
| distribution\_arn | CloudFront distribution ARN: the `AWS:SourceArn` that the site's and each mirror's bucket policy name as their reader. |
| distribution\_id | CloudFront distribution ID (use for `aws cloudfront create-invalidation`). |
| function\_qualified\_arn | ARN of the sign-in function's published version, which the distribution runs on viewer request. |
| mirror\_readers | One entry per mirror, keyed like `mirrors`: what that mirror's bucket must grant this site. Each entry is exactly one element of jaws-foundation `private-bucket`'s `cloudfront_readers`, `{ distribution_arn, prefixes }`, with the mirror's folders as `prefixes`. |
| url | URL of the site (`https://<domain_name>`). |
<!-- END_TF_DOCS -->

## License

[MIT](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/LICENSE)
