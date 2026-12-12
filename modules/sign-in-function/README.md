# sign-in-function

Part of [`Jaws-Platform/jaws-private-site/aws`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest) · [Terraform Registry](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/sign-in-function) · [Source](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/sign-in-function)

One private site's sign-in check: the Lambda@Edge function that CloudFront runs
on viewer request for every path of the site, the role it runs as, and the
site's Cognito app client. A request without a valid session for the site's
group is sent to the user pool's managed login. A signed-in request passes,
with its URI rewritten for the site or for a mirror's granted folder. The
function's code is in
[`function/`](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/sign-in-function/function).

## What it creates

- A Cognito app client, `name`, in the pool `user_pool_id`:
  - public, with no secret, and the authorization code grant only (the
    function adds PKCE to every sign-in);
  - scopes `openid` and `email`, and Cognito's own users only;
  - callback `https://<site_domain>/_auth/callback` and sign-out URL
    `https://<site_domain>/`;
  - auth flows `ALLOW_USER_AUTH` and `ALLOW_REFRESH_TOKEN_AUTH`;
  - ID and access tokens that last `id_token_minutes` (60 by default), and
    refresh tokens that last `refresh_token_hours` (12 by default), with no
    refresh token rotation;
  - user existence errors suppressed and token revocation on;
  - read access to `email`, `email_verified` and `name`, and write access to
    `name` only (see [The client's attributes](https://github.com/Jaws-Platform/terraform-aws-jaws-private-site/tree/main/modules/sign-in-function#the-clients-attributes)).
- Cognito's default managed login branding for the client. A client created
  through the API has no managed login pages until a style is applied.
- An IAM role, `name`, that `lambda.amazonaws.com` and
  `edgelambda.amazonaws.com` can assume. Its one inline policy lets it write
  the function's own logs, and nothing else.
- The package: a zip of the function's modules (`function/*.mjs` without the
  tests) and a rendered `config.json`.
- The Lambda function, `name`: `index.handler` on `nodejs24.x`, `x86_64`,
  configured with 128 MB and a 5-second timeout. Every change
  to the package publishes a new version, and `qualified_arn` is the latest.

Everything runs in `us-east-1`; the module has a precondition that fails the
plan in any other region. The role and the function are tagged
`Component = "sign-in-function"` and `Name`. The app client, its branding and
the inline policy take no tags. All other tags come from the caller's provider
`default_tags`.

The sign-in callback gives the code exchange and any signing-key lookup four
seconds in total. A slow first exchange can use more than two seconds. If the
deadline expires, the function logs `callback-timeout` and returns 400 without
setting a session or retrying the code. Outside the callback, each request to
Cognito still has a two-second timeout.

## No environment variables

Lambda@Edge doesn't support Lambda environment variables (CloudFront Developer
Guide, [Restrictions on Lambda@Edge](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/lambda-at-edge-function-restrictions.html)).
So the module renders the site's settings into `config.json` and packages it
beside the code, and `index.mjs` reads it when the function loads:

```json
{
  "clientId": "1example23456789",
  "group": "acme-internal",
  "issuer": "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEfGhI",
  "mirrors": { "paperwork": ["documents/formation/", "documents/compliance/"] },
  "region": "us-east-1",
  "signInDomain": "sign-in.example.com",
  "siteDomain": "internal.example.com",
  "userPoolId": "us-east-1_AbCdEfGhI"
}
```

It holds no secret: the client is public, and the function checks tokens
against the pool's public keys. The `config` output is the same JSON. A change
to any input in it, `mirrors` included, changes the package and publishes a new
version, which takes effect once the distribution runs the new
`qualified_arn`.

`mirrors` takes the same keys and folders as `distribution`'s `mirrors`, and the
same rules:

- kebab-case keys, and at least one folder per mirror;
- folders that are key prefixes ending in `/`, such as `documents/formation/`,
  whose segments hold only ASCII letters, digits, `.`, `_` and `-`, so no `*`,
  `?`, spaces or other punctuation;
- no empty, `.` or `..` segment, and no two folders of a mirror that overlap or
  repeat.

The function strips `/files/<key>` from any path under a granted folder, so a
looser rule here would widen what it sends to a mirror.

## The client's attributes

Without a write list, a Cognito app client may write every attribute. With
`ALLOW_USER_AUTH`, a user can sign in through this public client with the
Cognito API instead of managed login, and get an access token that may call
`UpdateUserAttributes` on every attribute the client may write. Attributes are
shared by every client of the pool, so that user could change their own email,
which every client's ID tokens then carry. AWS:
"If you use an attribute for authorization decisions, … remove that attribute
from the `WriteAttributes` of every app client in your user pool"
([CreateUserPoolClient](https://docs.aws.amazon.com/cognito-user-identity-pools/latest/APIReference/API_CreateUserPoolClient.html)).

So the client writes `name` only. An empty list would not do: Cognito reads it
as no list, which is every attribute. The client reads `email` and
`email_verified`, which go into the ID token, and `name`, because Cognito is
reported to refuse a client that may write an attribute it can't read.

## Logs

Lambda@Edge logs in the region whose edge location served the request, not in
`us-east-1`. The log group is `/aws/lambda/us-east-1.<name>` in every region:
Lambda@Edge keeps the `us-east-1.` prefix wherever the function runs
([Edge function logs](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/edge-functions-logs.html)).
The role may create and write those log groups, in any region, and no others.

- Lambda creates each group on first use, with no retention: its events never
  expire. Set a retention policy in each region if you want one.
- The function logs one JSON line per request, `{"outcome": …, "path": …}`.
  The path is the URI only, never the query string, a cookie, a token, a code
  or an email. A path can name a document.
- To trace a failed sign-in, find the regions the function ran in on the
  CloudFront console's Lambda@Edge metrics, then read the log group in that
  region. CloudFront logs its validation errors for the function's responses
  under `/aws/cloudfront/`, through its `AWSServiceRoleForCloudFrontLogger`
  role.

## Deleting the function waits for CloudFront's replicas

CloudFront runs copies (replicas) of the function in many regions. Lambda
deletes a Lambda@Edge function only after CloudFront has deleted its replicas,
which starts once no distribution uses the function and is "typically …
within a few hours"
([Delete Lambda@Edge functions and replicas](https://docs.aws.amazon.com/AmazonCloudFront/latest/DeveloperGuide/lambda-edge-delete-replicas.html)).
The AWS provider retries the deletion while Lambda answers that it "is a
replicated function", for its 10-minute delete timeout.

- **Removing a site.** The apply deletes the distribution, then fails on the
  function after 10 minutes. The role and the app client wait for the function.
  Apply again a few hours later to delete all three.
- **Renaming (`name`).** It replaces the function and the role. The function is
  created before the old one is destroyed, so the distribution moves to the new
  version first. Deleting the old one then fails in the same way, and a later
  apply finishes.
- **Updating the code or `config.json`.** Nothing is deleted: each change
  publishes a new version, and the module never deletes the old ones.

## Notes

- **Plan and apply in the same working directory.** `archive_file` writes the
  zip to `.terraform/sign-in-function/<name>.zip` under the root module when it
  is read, which is during plan once every input is known, and the function
  uploads it at apply. Applying a saved plan on another machine also needs that
  file.
- **Session lengths.** The function verifies the ID token offline, so a user
  removed from the pool or from the group keeps access until their ID token
  expires, `id_token_minutes` at most. Then the function tries the refresh
  token, which renews the session only for a user who is still in the pool and
  in the group. A removed user's refresh fails (Cognito refuses it, or the new
  ID token lacks the group), so they are sent to sign in, and the sign-in
  answers an account outside the group with a 403. A session ends when its
  refresh token expires, and the session cookies last 12 hours, whatever
  `refresh_token_hours` is. `id_token_minutes` may not exceed
  `refresh_token_hours` × 60, so the ID and access tokens never outlive the
  refresh token; the plan fails otherwise.
- **Signing out doesn't revoke the refresh token.** `/_auth/sign-out` clears
  the session cookies and ends the managed login session at Cognito's
  `/logout`, but the refresh token stays valid at Cognito until it expires, so
  a copy of it would still work. To revoke a user's refresh tokens, use
  `admin-user-global-sign-out`
  (`aws cognito-idp admin-user-global-sign-out --user-pool-id <id> --username <name>`).
  An ID token issued before that still passes the function's offline check
  until it expires, `id_token_minutes` at most.
- **Runtime.** The function runs on `nodejs24.x`, which AWS supports on
  Lambda@Edge ([AWS Lambda adds support for Node.js 24](https://aws.amazon.com/about-aws/whats-new/2025/11/aws-lambda-nodejs-24/)).
  Node.js 24 has no callback-style handlers; `index.handler` is async. Lambda
  deprecates `nodejs24.x` on April 30, 2028, blocks creating functions on it
  from June 1, 2028, and blocks updating them from July 1, 2028
  ([Lambda runtimes](https://docs.aws.amazon.com/lambda/latest/dg/lambda-runtimes.html)).
  Lambda@Edge can't create or update a function on a deprecated Node.js
  runtime, so from April 30, 2028 no change to the code or `config.json`
  deploys until the module moves to a newer runtime.

## Usage

Use this source once the [family version is indexed](https://registry.opentofu.org/v1/modules/jaws-platform/jaws-private-site/aws/versions).
The basic example uses the local checkout.

```hcl
provider "aws" {
  region = "us-east-1" # the only supported region
}

module "sign_in_function" {
  source  = "registry.opentofu.org/jaws-platform/jaws-private-site/aws//modules/sign-in-function"
  version = "0.3.2" # x-release-please-version

  name           = "acme-internal-sign-in"
  user_pool_id   = "us-east-1_AbCdEfGhI"
  issuer         = "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEfGhI"
  sign_in_domain = "sign-in.example.com"
  site_domain    = "internal.example.com"
  group          = "acme-internal"

  mirrors = {
    paperwork = ["documents/formation/", "documents/compliance/"]
  }
}
```

With the pool in the same configuration, pass the `user_pool_id`, `issuer` and
`sign_in_domain` outputs of
[`user-pool`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/user-pool)
instead. Pass `qualified_arn` to
[`distribution`](https://registry.terraform.io/modules/Jaws-Platform/jaws-private-site/aws/latest/submodules/distribution)
as `viewer_request_lambda_arn`, with the same `mirrors` folders.

<!-- BEGIN_TF_DOCS -->
## Requirements

| Name | Version |
| ---- | ------- |
| terraform | >= 1.11 |
| archive | ~> 2.0 |
| aws | ~> 6.0 |

## Providers

| Name | Version |
| ---- | ------- |
| archive | ~> 2.0 |
| aws | ~> 6.0 |

## Modules

No modules.

## Resources

| Name | Type |
| ---- | ---- |
| [aws_cognito_managed_login_branding.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_managed_login_branding) | resource |
| [aws_cognito_user_pool_client.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/cognito_user_pool_client) | resource |
| [aws_iam_role.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role) | resource |
| [aws_iam_role_policy.logs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/iam_role_policy) | resource |
| [aws_lambda_function.this](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/resources/lambda_function) | resource |
| [archive_file.package](https://registry.terraform.io/providers/hashicorp/archive/latest/docs/data-sources/file) | data source |
| [aws_caller_identity.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/caller_identity) | data source |
| [aws_region.current](https://registry.terraform.io/providers/hashicorp/aws/latest/docs/data-sources/region) | data source |

## Inputs

| Name | Description | Type | Default | Required |
| ---- | ----------- | ---- | ------- | :------: |
| group | The user pool group whose members may read the site, in kebab-case (one of `user-pool`'s `group_names`). An ID token without it in `cognito:groups` is refused. | `string` | n/a | yes |
| issuer | Token issuer URL of the user pool (output `issuer` of `user-pool`): `https://cognito-idp.us-east-1.amazonaws.com/<user_pool_id>`. The function accepts only ID tokens whose `iss` is exactly this. | `string` | n/a | yes |
| name | Name of the function, its role and its app client, in kebab-case and at most 64 characters, for example `acme-internal-sign-in`. | `string` | n/a | yes |
| sign\_in\_domain | The user pool's sign-in (managed login) domain (output `sign_in_domain` of `user-pool`), for example `sign-in.example.com`. The function sends viewers there to sign in and trades codes for tokens there. | `string` | n/a | yes |
| site\_domain | FQDN the site is served on, for example `internal.example.com`. The app client's callback is `https://<site_domain>/_auth/callback` and its sign-out URL `https://<site_domain>/`. | `string` | n/a | yes |
| user\_pool\_id | ID of the Cognito user pool the site signs in against (output `user_pool_id` of `user-pool`), in `us-east-1`. | `string` | n/a | yes |
| id\_token\_minutes | How long an ID token (and an access token) lasts, in minutes: 5 to 1440, as Cognito allows, and no longer than the refresh token (`refresh_token_hours` × 60). The function verifies the ID token offline, so a user removed from the pool or the group keeps access until theirs expires. | `number` | `60` | no |
| mirrors | The granted folders of other private buckets that the site serves, keyed by the mirror's project key (kebab-case): the same keys and folders as `distribution`'s `mirrors`, without the bucket. Each folder is a key prefix ending in `/`, for example `documents/formation/`. The function serves `/files/<key>/<folder>…` from that mirror, with the `/files/<key>` prefix stripped, and every other path from the site. | `map(list(string))` | `{}` | no |
| refresh\_token\_hours | How long a refresh token lasts, in hours: 1 to 87600, as Cognito allows. A session ends when it expires. The session cookies last 12 hours whatever this is, so a longer refresh token doesn't make a session longer. | `number` | `12` | no |

## Outputs

| Name | Description |
| ---- | ----------- |
| client\_id | ID of the site's Cognito app client (public, authorization code grant with PKCE). |
| config | The rendered `config.json` packaged beside the function's code: the pool, the client, the domains, the group and the mirrors' folders. It holds no secret. |
| function\_name | Name of the Lambda@Edge function, `name`. Its logs are in `/aws/lambda/us-east-1.<function_name>`, in each region that served a request. |
| qualified\_arn | ARN of the function's latest published version, for `distribution`'s `viewer_request_lambda_arn`. It changes whenever the package does. |
| role\_arn | ARN of the function's execution role. |
<!-- END_TF_DOCS -->
