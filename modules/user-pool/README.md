# user-pool

Part of [`Jaws-Platform/jaws-private-site/aws`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest) · [Terraform Registry](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/user-pool) · [Source](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/user-pool)

The platform-wide Cognito user pool that every private site signs in against:
users are created by an administrator (no self sign-up), MFA is required, and
sign-in happens on a custom domain served by managed login (v2). Users and
groups are inputs; use one group per private site.

## What it creates

- A Cognito user pool on the `ESSENTIALS` tier with `deletion_protection =
  "ACTIVE"` and `prevent_destroy`; only administrators create users;
  `mfa_configuration = "ON"` with software-token (authenticator app) MFA;
  password as the only first factor; account recovery by verified email only;
  usernames not case sensitive.
- An ACM certificate for `domain_name`, validated through Route 53 DNS, and a
  user pool domain on it with `managed_login_version = 2`.
- Route 53 `A` and `AAAA` alias records for `domain_name`, pointing at the
  domain's CloudFront distribution.
- One user per entry of `users`, with a verified email. Cognito emails each
  one an invitation (`desired_delivery_mediums = ["EMAIL"]`) with a temporary
  password; on first sign-in managed login prompts them to set a password and
  register an authenticator app.
- One group per entry of `groups`, and one membership per listed member.

Everything runs in `us-east-1`; the module has a precondition that fails the
plan in any other region. Every taggable resource (the pool and the certificate) is tagged
`Component = "user-pool"` and `Name`; all other tags come from the caller's provider
`default_tags`.

## Passkeys and required MFA

What AWS documents (Amazon Cognito Developer Guide, "Adding MFA to a user pool"
and "Authentication flows", passkey sections):

- With MFA required, `WEB_AUTHN` may be a first factor only when the pool's
  `WebAuthnConfiguration` sets `FactorConfiguration` to
  `MULTI_FACTOR_WITH_USER_VERIFICATION`. A passkey with user verification then
  counts as MFA by itself. Passkeys cannot be a second factor after a password.
  Otherwise "users can either have MFA or sign in with passwordless factors".
- The AWS provider (6.74.0, checked with `terraform validate` against its
  schema) has no `factor_configuration` argument in `web_authn_configuration`,
  so that mode cannot be set from Terraform.
- Cognito's default relying party ID with managed login is the custom domain's
  name. Changing the relying party ID makes users register their passkeys again.

So this module keeps MFA `ON` and does **not** enable `WEB_AUTHN`:
`allowed_first_auth_factors = ["PASSWORD"]` and no `web_authn_configuration`.
The conclusion is from the documentation and the provider schema; it was not
exercised against a live pool, because this repository never applies. Revisit
it once the provider exposes `factor_configuration`, and decide then whether a
passkey with user verification may stand in for the authenticator app.

## Notes

- **The domain.** `domain_name` should not change once users have signed in:
  if passkeys are enabled later, they are bound to the domain (the relying
  party ID), and a change makes every user register them again. Changing it
  also replaces the certificate and the domain.
- **Parent domain A record.** Cognito only creates a custom domain when the
  parent domain (for example `example.com` for `sign-in.example.com`) resolves,
  so the parent must have an A record (any address; a placeholder works).
  Create it before the first apply.
- **Cutting someone off.** In this order:
  1. `aws cognito-idp admin-disable-user --user-pool-id <user_pool_id>
     --username <user name>`, which acts at once. AWS says AdminDisableUser
     "revokes all access tokens for the user" and that "a deactivated user
     can't sign in". The module ignores changes to a user's `enabled`, so later
     applies do not re-enable them.
  2. `aws cognito-idp admin-user-global-sign-out --user-pool-id
     <user_pool_id> --username <user name>`. Run it **before** any apply that
     deletes the user: it fails with `UserNotFoundException` on a deleted
     user. AWS says it invalidates the identity, access and refresh tokens,
     that Cognito "no longer accepts a signed-out user's refresh tokens in
     refresh requests", and that it "doesn't clear the managed login session
     cookie" (that needs the browser sent to the logout endpoint).
  3. Optionally remove them from `users`, or from the site's group in
     `groups`, and apply.
  4. To let them back in: `aws cognito-idp admin-enable-user
     --user-pool-id <user_pool_id> --username <user name>`.

  Know the remaining window. Each private site's edge function verifies its
  ID-token cookie offline, so a site still honors an ID token already issued
  until it expires: `id_token_minutes` on the site's app client, 60 by default.
  AWS: "Other requests might be valid until your user's token expires."

  Sources:
  [AdminDisableUser](https://docs.aws.amazon.com/cognito-user-identity-pools/latest/APIReference/API_AdminDisableUser.html),
  [AdminUserGlobalSignOut](https://docs.aws.amazon.com/cognito-user-identity-pools/latest/APIReference/API_AdminUserGlobalSignOut.html).
- **Email changes** need verification before they take effect
  (`attributes_require_verification_before_update = ["email"]`), so the verified
  recovery address is never replaced by an unverified one.
- **Changing a user's email in `users`** probably does not take effect, because
  with `attributes_require_verification_before_update` the provider sends
  `email` without `email_verified`. Change it once by hand, after which the
  plan is clean:

  ```sh
  aws cognito-idp admin-update-user-attributes --user-pool-id <user_pool_id> \
    --username <user name> \
    --user-attributes Name=email,Value=<new> Name=email_verified,Value=true
  ```

  This follows from the documentation and was not tested against a live pool.
- **An expired invitation** is resent with `aws cognito-idp admin-create-user
  --user-pool-id <user_pool_id> --username <user name> --message-action RESEND`.
- **Invitation email** is sent by Cognito's default sender, which has a low
  daily limit; that is enough for an administrator-managed pool.

## Usage

Use this source once the [family version is indexed](https://registry.opentofu.org/v1/modules/jaws-platform/jaws-private-site/aws/versions).
The basic example uses the local checkout.

```hcl
provider "aws" {
  region = "us-east-1" # the only supported region
}

module "user_pool" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws//modules/user-pool"
  version = "0.3.1" # x-release-please-version

  name        = "acme-platform"
  domain_name = "sign-in.example.com"
  zone_id     = "Z0123456789ABCDEFGHIJ"

  users = {
    alice = { email = "user@example.com" }
  }

  groups = {
    guitar = ["alice"]
  }
}
```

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
| [aws_cognito_user.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user) | resource |
| [aws_cognito_user_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_group) | resource |
| [aws_cognito_user_in_group.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_in_group) | resource |
| [aws_cognito_user_pool.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_pool) | resource |
| [aws_cognito_user_pool_domain.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_pool_domain) | resource |
| [aws_route53_record.alias](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_route53_record.validation](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/route53_record) | resource |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| domain\_name | FQDN of the sign-in (managed login) domain, for example `sign-in.example.com`. An ACM certificate is issued for exactly this name. Cognito requires an A record at its parent domain (for example `example.com`). | `string` | n/a | yes |
| name | Name of the user pool, in kebab-case, for example `acme-platform`. | `string` | n/a | yes |
| users | Users to create, keyed by user name (1-128 characters of `A-Z a-z 0-9 + = , . @ _ -`). Cognito emails each an invitation with a temporary password. At least one user, and no two with the same email. | <pre>map(object({<br/>    email = string<br/>  }))</pre> | n/a | yes |
| zone\_id | Route 53 hosted zone ID that holds `domain_name`: the certificate validation and alias records are created there. | `string` | n/a | yes |
| groups | Groups to create, one per private site: group name (kebab-case) to the user names that belong to it. Every member must be a key of `users`. | `map(list(string))` | `{}` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| group\_names | Names of the groups, one per private site. |
| issuer | Token issuer URL of the pool (the `iss` claim): `https://cognito-idp.us-east-1.amazonaws.com/<id>`. |
| sign\_in\_domain | The sign-in domain, `domain_name`. |
| user\_pool\_arn | ARN of the user pool. |
| user\_pool\_id | ID of the user pool. |
<!-- END_TF_DOCS -->
