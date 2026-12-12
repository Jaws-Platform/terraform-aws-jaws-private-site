# distribution

Part of [`Jaws-Platform/jaws-private-site/aws`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest) · [Terraform Registry](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/distribution) · [Source](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/distribution)

Serves a private static site through CloudFront. A Lambda@Edge sign-in function
checks every request on viewer request, and nothing from the site's bucket or a
mirror's is served without a valid sign-in. There is no custom error page, which
CloudFront would serve without running the function. The site comes from the
`prod/` prefix of its bucket. Folders of other private buckets, called
mirrors, can be served beside it, a granted folder at a time, under
`/files/<key>/<folder>`.

## What it creates

- An ACM certificate for `domain_name`, validated through Route 53 DNS.
- An origin access control (OAC) for the site's bucket, `<bucket_name>/prod`,
  and one for each mirror's bucket, `<bucket_name>/files/<key>`. Neither a
  bucket name nor a key can contain `/`, so no two OAC names collide, within a
  site or across sites. A plan whose OAC name would exceed CloudFront's 64
  characters fails with a message naming it.
- A response headers policy, `<bucket_name>-private`, on every behavior (see
  Response headers, below).
- With at least one mirror, an origin request policy, `<bucket_name>-listing`,
  on every mirror behavior (see Listing a folder, below).
- A CloudFront distribution that:
  - serves `bucket_regional_domain_name` at `/prod` on its default behavior,
    with the managed `CachingOptimized` cache policy
  - has one cache behavior per mirror and granted folder, with the managed
    `CachingDisabled` cache policy
  - runs `viewer_request_lambda_arn` on viewer request on every behavior
  - redirects HTTP to HTTPS, requires `TLSv1.2_2021`, enables HTTP/2, HTTP/3
    and IPv6, on `PriceClass_100`
  - has no default root object: the edge function serves `/index.html` for
    `/` (see below)
  - has no custom error page (see No error page, below): a missing object
    returns S3's own error
- Route 53 `A` and `AAAA` alias records for `domain_name`.

Everything runs in `us-east-1`; the module has a precondition that fails the
plan in any other region. Every taggable resource is tagged
`Component = "distribution"`. All other tags come from the caller's provider
`default_tags`.

## Every behavior runs the sign-in function

The default behavior and each mirror behavior run the function on viewer
request, with `include_body = false`. A cache behavior is chosen on the
viewer's path before the function runs, so a behavior without it would serve
its paths to anyone.

There is no CloudFront Function. A cache behavior can't have both a CloudFront
Function and a Lambda@Edge function on viewer request, so the sign-in function
also does the index rewrite that a public site's CloudFront Function does, on
the site's own paths only, never on a mirror's: `/` becomes `/index.html`, and
`/dir/` and `/dir` become `/dir/index.html`.

So the distribution has no default root object. The function rewrites a folder
listing to the mirror bucket's root, `/` (see Listing a folder, below), and a
default root object applied after that rewrite would turn every listing into a
`GetObject` of `index.html`.

`viewer_request_lambda_arn` must be a published version in `us-east-1`, as
CloudFront requires. An unqualified ARN and `$LATEST` are refused.
[`sign-in-function`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/sign-in-function)
publishes one.

## No error page

The distribution has no `custom_error_response`. CloudFront fetches a custom
error page without running the viewer-request function, so a page such as
`/404.html` would be served without the sign-in check: on a request CloudFront
refuses itself, such as a `POST` from someone who isn't signed in, and on any
403 or 404 from an origin.

So a missing object returns S3's own error. The site's bucket answers `403
AccessDenied` for a key it doesn't hold, because the distribution may not list
it. A site that wants a friendly not-found page must handle it in its own pages,
client-side.

## Mirrors

Each entry of `mirrors` adds an origin for that bucket, with its own OAC and no
origin path, and a cache behavior for each of its `folders` on the path
`/files/<key>/<folder>*`, for example `/files/paperwork/documents/formation/*`.
The behaviors are sorted by pattern, so the plan is stable.

Only the granted folders are routed to a mirror. A request under
`/files/<key>/` but outside every granted folder matches no mirror behavior: it
falls to the default behavior, which looks for it in the site's bucket and gets
S3's error. A folder is a key prefix ending in `/`, never the bucket's root,
with no `.` or `..` segment. Each segment uses only ASCII letters, digits, `.`,
`_` and `-`: the one set that both CloudFront path patterns and
jaws-foundation's `cloudfront_readers` accept, with nothing CloudFront reads as
a wildcard (`*`, `?`). Two folders of one mirror may not overlap.

**The edge function must strip `/files/<key>/` from a mirror's paths.** The
origin has no origin path, so what is left after the prefix is the object's
key in the mirror's bucket. The `mirror_path_prefixes` output maps each key to
its prefix, for the function's configuration, and `mirror_path_patterns` lists
the behaviors' patterns, sorted, so a configuration can check that the
function's folders and the mirrors' grants match them.

Nothing on a mirror behavior is cached, errors included: the managed
`CachingDisabled` policy caches no error status code. A replaced document is
never served stale, a just-uploaded one never stays missing, and since every
folder listing reaches the origin as `/`, no listing is ever answered with
another's cached error.

This module serves at most 24 mirror folders per distribution, across every
mirror: a deliberate cap. A plan with more fails and says so.

Each mirror's bucket policy must let this distribution read its granted folders:
`s3:GetObject` on `<folder>*` and `s3:ListBucket` with an `s3:prefix` condition
under the folders, to the service principal `cloudfront.amazonaws.com` on the
condition that `AWS:SourceArn` is `distribution_arn`. The bucket must use SSE-S3,
which an OAC reads with no key policy.

## Listing a folder

A `GET` to a granted folder's path ending in `/`, such as
`/files/paperwork/documents/formation/`, is a listing. The edge function
rewrites it to the mirror bucket's root with the query
`list-type=2&prefix=<folder>`, carrying any `continuation-token`, and the OAC
signs it as `ListObjectsV2`. **Listing goes through the bucket's root**, behind
the same sign-in and the same folder boundary, which the bucket policy's
`s3:prefix` condition enforces.

**A listing is recursive.** It has no `delimiter`, so it returns every key
under the granted folder, sub-folders included, and its `prefix` is always
exactly the granted folder, whatever the viewer asks for. S3 answers with at
most 1000 keys a page: when `IsTruncated` is `true`, ask for the same folder
again with `?continuation-token=<NextContinuationToken>`, percent-encoded. The
site groups the keys by path itself.

That is what the listing origin request policy is for. CloudFront forwards no
query string to an origin unless a policy names it, so mirror behaviors forward
exactly `list-type`, `prefix`, `delimiter` and `continuation-token`, with no
headers and no cookies. The policy applies to every request on a mirror
behavior. The edge function builds a listing's query itself, with no
`delimiter`, and clears the query string on every other request it passes, so
no viewer's query reaches a mirror. Anything else on a mirror behavior still
meets the bucket policy's folder grants.

## Response headers

Every behavior uses the `<bucket_name>-private` response headers policy:

- the security headers of AWS's managed `SecurityHeadersPolicy`, with the same
  values and origin overrides as the
  [CloudFront Developer Guide](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/using-managed-response-headers-policies.html#managed-response-headers-policies-security)
  lists: `Strict-Transport-Security: max-age=31536000`,
  `X-Content-Type-Options: nosniff` (which replaces the origin's),
  `X-Frame-Options: SAMEORIGIN`,
  `Referrer-Policy: strict-origin-when-cross-origin` and
  `X-XSS-Protection: 1; mode=block`;
- `Cache-Control: private, no-store` and `X-Robots-Tag: noindex`, both
  replacing the origin's, so no browser or shared cache keeps a private page
  and no search engine indexes one.

CloudFront may still cache the site's own pages at the edge: the sign-in runs
on viewer request, before the cache.

## Usage

Use this source once the [family version is indexed](https://registry.opentofu.org/v1/modules/jaws-platform/jaws-private-site/aws/versions).
The basic example uses the local checkout.

```hcl
provider "aws" {
  region = "us-east-1" # the only supported region
}

module "distribution" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws//modules/distribution"
  version = "0.3.1" # x-release-please-version

  bucket_name                 = "acme-internal"
  bucket_regional_domain_name = "acme-internal.s3.us-east-1.amazonaws.com"
  domain_name                 = "internal.example.com"
  zone_id                     = "Z0123456789ABCDEFGHIJ"
  viewer_request_lambda_arn   = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"

  mirrors = {
    paperwork = {
      bucket_regional_domain_name = "acme-paperwork.s3.us-east-1.amazonaws.com"
      folders                     = ["documents/formation/", "documents/compliance/"]
    }
  }
}
```

With the bucket and the function in the same configuration, pass the outputs
of [`site-bucket`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/site-bucket)
and [`sign-in-function`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/sign-in-function)
instead. The site's bucket names `distribution_arn` among its readers.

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
| [aws_acm_certificate.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate) | resource |
| [aws_acm_certificate_validation.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/acm_certificate_validation) | resource |
| [aws_cloudfront_distribution.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_distribution) | resource |
| [aws_cloudfront_origin_access_control.mirror](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_origin_access_control) | resource |
| [aws_cloudfront_origin_access_control.site](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_origin_access_control) | resource |
| [aws_cloudfront_origin_request_policy.listing](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_origin_request_policy) | resource |
| [aws_cloudfront_response_headers_policy.private](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cloudfront_response_headers_policy) | resource |
| [aws_route53_record.alias](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_route53_record.validation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_cloudfront_cache_policy.caching_disabled](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/cloudfront_cache_policy) | data source |
| [aws_cloudfront_cache_policy.caching_optimized](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/cloudfront_cache_policy) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| bucket\_name | Name of the site's bucket (output `name` of `site-bucket`, `<name_root>-<project>`). It names the distribution's origin access controls and policies. | `string` | n/a | yes |
| bucket\_regional\_domain\_name | Regional domain name of the site's bucket (output `regional_domain_name` of `site-bucket`). The site is served from its `prod/` prefix. | `string` | n/a | yes |
| domain\_name | FQDN the site is served on, for example `internal.example.com`. An ACM certificate is issued for exactly this name. | `string` | n/a | yes |
| viewer\_request\_lambda\_arn | Version-qualified ARN of the Lambda@Edge sign-in function (output of `sign-in-function`), run on viewer request for every behavior. It must be a published version in `us-east-1`: CloudFront refuses `$LATEST` and unqualified ARNs. | `string` | n/a | yes |
| zone\_id | Route 53 hosted zone ID that contains `domain_name`. Validation and alias records are created in it. | `string` | n/a | yes |
| mirrors | Other private buckets whose granted folders the site serves, keyed by the mirror's project key (kebab-case). Each folder is a key prefix of the mirror's bucket ending in `/`, for example `documents/formation/`, and is served at `/files/<key>/<folder>`. Only those folders are routed to the mirror: every other path under `/files/<key>/` falls to the site. This module serves at most 24 folders in total, across every mirror. | <pre>map(object({<br/>    bucket_regional_domain_name = string<br/>    folders                     = list(string)<br/>  }))</pre> | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| distribution\_arn | CloudFront distribution ARN: the `AWS:SourceArn` that the site's and each mirror's bucket policy name as their reader. |
| distribution\_id | CloudFront distribution ID (use for `aws cloudfront create-invalidation`). |
| mirror\_path\_patterns | The path pattern of every mirror behavior, `/files/<key>/<folder>*`, sorted as the behaviors are: the paths routed to a mirror. The sign-in function's folders and each mirror's grants must give the same list. |
| mirror\_path\_prefixes | Each mirror's key mapped to the path prefix it is served under, `/files/<key>/`. The edge function strips it from a mirror's requests, so its configuration uses the same map. |
| url | Public URL of the site (`https://<domain_name>`). |
| viewer\_request\_lambda\_arn | The function version every behavior runs on viewer request: the same `viewer_request_lambda_arn` that each behavior's Lambda@Edge association is given. A configuration can check against it which sign-in function guards the site. |
<!-- END_TF_DOCS -->
