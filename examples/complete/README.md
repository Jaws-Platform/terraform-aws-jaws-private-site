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

From this directory with OpenTofu 1.13.11, run

```sh
tofu init -backend=false -input=false
tofu validate
tofu test
```

The test uses mocked providers and plans the pool and site together.
A conventional `tofu plan` would query AWS and requires credentials.

## From the OpenTofu Registry

Once the [version is indexed](https://registry.opentofu.org/v1/modules/jaws-platform/jaws-private-site/aws/versions),
replace the two relative sources in a fresh copy of this example and add
both version pins. Repeat the commands above.

```hcl
module "user_pool" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws//modules/user-pool"
  version = "0.3.2" # x-release-please-version
  # ...
}

module "private_site" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws"
  version = "0.3.2" # x-release-please-version
  # ...
}
```
