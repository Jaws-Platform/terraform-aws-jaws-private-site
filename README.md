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
| `site-bucket` | The site's bucket. Only its distribution and the named admins read objects; only the named writers write `prod/`. |
| `distribution` | The certificate, the CloudFront distribution with the sign-in function on every behavior, other buckets' folders as extra origins, private response headers, and the DNS records. |
| `user-pool` | The Cognito user pool shared by every private site: admin-created users only, MFA required, passkeys, a custom sign-in domain, and groups. |
| `sign-in-function` | One site's Lambda@Edge sign-in function, its role and its Cognito app client. |

The root module, one private site, composes `site-bucket`, `sign-in-function`
and `distribution` against a user pool. The modules are being built: see the
[CHANGELOG](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/CHANGELOG.md)
for what each release holds.

## Contributing

See [CONTRIBUTING.md](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/CONTRIBUTING.md).
Coding agents start with [AGENTS.md](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/AGENTS.md).

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.11 |

## Providers

No providers.

## Modules

No modules.

## Resources

No resources.

## Inputs

No inputs.

## Outputs

No outputs.
<!-- END_TF_DOCS -->

## License

[MIT](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/blob/main/LICENSE)
