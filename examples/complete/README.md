# complete

The whole picture in one configuration: the platform's Cognito user pool, and
one private site that signs in against it and serves two folders of another
private bucket. It builds:

- the user pool `acme-sign-in`, with its sign-in domain `sign-in.example.com`,
  one user, `alice` (`user@example.com`), and the site's group, `internal`;
- the private site `internal.example.com`: the bucket `acme-internal`, the
  sign-in function `acme-internal-sign-in` with its role and app client, and the
  distribution with its certificate and DNS records;
- routes for `/files/paperwork/documents/formation/` and
  `/files/paperwork/documents/compliance/` to the `acme-paperwork` bucket.

It doesn't change the paperwork bucket. The `paperwork_reader` output is the
entry that bucket's jaws-foundation `private-bucket` must add to its
`cloudfront_readers`. The names, the zone ID and the account ID in the ARNs are
placeholders. Before applying anything like it, read
[What the caller must do](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site#what-the-caller-must-do).

## Running it

`terraform init && terraform validate` needs nothing else, and is all this
repository's checks run. `terraform init && terraform plan` needs AWS
credentials for the target account, because the providers read the account,
the region and CloudFront's managed policies.

## From the Registry

Outside this repository, the sources are the Registry's:

```hcl
module "user_pool" {
  source  = "Jaws-Platform/jaws-private-site/aws//modules/user-pool"
  version = "0.3.0" # x-release-please-version
  # ...
}

module "private_site" {
  source  = "Jaws-Platform/jaws-private-site/aws"
  version = "0.3.0" # x-release-please-version
  # ...
}
```
