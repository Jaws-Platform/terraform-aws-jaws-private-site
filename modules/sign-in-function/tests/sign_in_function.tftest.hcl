mock_provider "aws" {
  mock_data "aws_region" {
    defaults = {
      region = "us-east-1"
    }
  }

  mock_data "aws_caller_identity" {
    defaults = {
      account_id = "123456789012"
    }
  }

  mock_resource "aws_cognito_user_pool_client" {
    defaults = {
      id = "1example23456789"
    }
  }

  mock_resource "aws_iam_role" {
    defaults = {
      arn = "arn:aws:iam::123456789012:role/acme-internal-sign-in"
    }
  }

  mock_resource "aws_lambda_function" {
    defaults = {
      arn           = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in"
      qualified_arn = "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"
      version       = "1"
    }
  }
}

mock_provider "aws" {
  alias = "wrong_region"

  mock_data "aws_region" {
    defaults = {
      region = "eu-west-1"
    }
  }
}

mock_provider "archive" {
  mock_data "archive_file" {
    defaults = {
      output_base64sha256 = "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    }
  }
}

variables {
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

run "client_is_public_with_code_flow" {
  command = plan

  assert {
    condition     = aws_cognito_user_pool_client.this.name == "acme-internal-sign-in" && aws_cognito_user_pool_client.this.user_pool_id == "us-east-1_AbCdEfGhI"
    error_message = "the app client must be named name, in user_pool_id"
  }

  assert {
    condition     = aws_cognito_user_pool_client.this.generate_secret == false
    error_message = "the app client must be public: no secret (the edge function can't keep one)"
  }

  assert {
    condition     = toset(aws_cognito_user_pool_client.this.allowed_oauth_flows) == toset(["code"]) && aws_cognito_user_pool_client.this.allowed_oauth_flows_user_pool_client == true
    error_message = "the authorization code grant must be the only OAuth flow, and OAuth must be on"
  }

  assert {
    condition     = toset(aws_cognito_user_pool_client.this.allowed_oauth_scopes) == toset(["openid", "email"]) && toset(aws_cognito_user_pool_client.this.supported_identity_providers) == toset(["COGNITO"])
    error_message = "scopes must be openid and email only (no aws.cognito.signin.user.admin), with Cognito as the only identity provider"
  }

  assert {
    condition     = toset(aws_cognito_user_pool_client.this.callback_urls) == toset(["https://internal.example.com/_auth/callback"]) && toset(aws_cognito_user_pool_client.this.logout_urls) == toset(["https://internal.example.com/"])
    error_message = "the callback must be https://<site_domain>/_auth/callback and the sign-out URL https://<site_domain>/"
  }

  assert {
    condition     = toset(aws_cognito_user_pool_client.this.explicit_auth_flows) == toset(["ALLOW_USER_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"])
    error_message = "explicit auth flows must be ALLOW_USER_AUTH and ALLOW_REFRESH_TOKEN_AUTH only"
  }

  assert {
    condition     = aws_cognito_user_pool_client.this.id_token_validity == 60 && aws_cognito_user_pool_client.this.access_token_validity == 60 && aws_cognito_user_pool_client.this.refresh_token_validity == 12
    error_message = "by default the ID and access tokens last 60 minutes and the refresh token 12 hours"
  }

  assert {
    condition = (
      aws_cognito_user_pool_client.this.token_validity_units[0].id_token == "minutes"
      && aws_cognito_user_pool_client.this.token_validity_units[0].access_token == "minutes"
      && aws_cognito_user_pool_client.this.token_validity_units[0].refresh_token == "hours"
    )
    error_message = "token lengths must be in minutes (ID, access) and hours (refresh)"
  }

  assert {
    condition     = aws_cognito_user_pool_client.this.prevent_user_existence_errors == "ENABLED" && aws_cognito_user_pool_client.this.enable_token_revocation == true
    error_message = "user existence errors must be suppressed and token revocation on"
  }

  assert {
    condition     = length(aws_cognito_user_pool_client.this.refresh_token_rotation) == 0
    error_message = "refresh token rotation must stay off: the function keeps the refresh cookie it was first given"
  }

  # A user who signs in through the public client with ALLOW_USER_AUTH gets an
  # access token that may call UpdateUserAttributes on every attribute in
  # write_attributes. Left unset, that is every attribute, email included.
  assert {
    condition     = length(aws_cognito_user_pool_client.this.write_attributes) > 0 && !contains(aws_cognito_user_pool_client.this.write_attributes, "email") && !contains(aws_cognito_user_pool_client.this.write_attributes, "phone_number")
    error_message = "write_attributes must be an explicit list without email (an empty list means every attribute)"
  }

  assert {
    condition     = toset(aws_cognito_user_pool_client.this.write_attributes) == toset(["name"])
    error_message = "the client may write only name"
  }

  assert {
    condition     = toset(aws_cognito_user_pool_client.this.read_attributes) == toset(["email", "email_verified", "name"])
    error_message = "the client reads email and email_verified for the ID token, and name, which it may write"
  }

  assert {
    condition     = aws_cognito_managed_login_branding.this.user_pool_id == "us-east-1_AbCdEfGhI" && aws_cognito_managed_login_branding.this.client_id == "1example23456789" && aws_cognito_managed_login_branding.this.use_cognito_provided_values == true
    error_message = "the client must have Cognito's default managed login branding, without which managed login doesn't serve it"
  }
}

run "token_lengths_are_inputs" {
  command = plan

  variables {
    id_token_minutes    = 15
    refresh_token_hours = 8
  }

  assert {
    condition     = aws_cognito_user_pool_client.this.id_token_validity == 15 && aws_cognito_user_pool_client.this.access_token_validity == 15 && aws_cognito_user_pool_client.this.refresh_token_validity == 8
    error_message = "id_token_minutes must set the ID and access tokens, and refresh_token_hours the refresh token"
  }
}

run "role_trusts_edge_lambda" {
  command = plan

  assert {
    condition     = aws_iam_role.this.name == "acme-internal-sign-in"
    error_message = "the role must be named name"
  }

  assert {
    condition     = length(jsondecode(aws_iam_role.this.assume_role_policy).Statement) == 1
    error_message = "the trust policy must have exactly one statement"
  }

  assert {
    condition = (
      jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Effect == "Allow"
      && jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Action == "sts:AssumeRole"
      && toset(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal.Service) == toset(["lambda.amazonaws.com", "edgelambda.amazonaws.com"])
      && keys(jsondecode(aws_iam_role.this.assume_role_policy).Statement[0].Principal) == ["Service"]
    )
    error_message = "the role must be assumable by lambda.amazonaws.com and edgelambda.amazonaws.com, and nobody else"
  }

  assert {
    condition     = aws_iam_role.this.tags["Component"] == "sign-in-function" && aws_iam_role.this.tags["Name"] == "acme-internal-sign-in"
    error_message = "the role must be tagged Component and Name"
  }
}

run "logs_only" {
  command = plan

  assert {
    condition     = aws_iam_role_policy.logs.role == "acme-internal-sign-in"
    error_message = "the inline policy must be on the function's role"
  }

  assert {
    condition     = length(jsondecode(aws_iam_role_policy.logs.policy).Statement) == 1
    error_message = "the inline policy must have exactly one statement"
  }

  assert {
    condition     = toset(keys(jsondecode(aws_iam_role_policy.logs.policy).Statement[0])) == toset(["Effect", "Action", "Resource"])
    error_message = "the statement must be a plain Allow of actions on a resource (no NotAction, NotResource or Condition)"
  }

  assert {
    condition = (
      jsondecode(aws_iam_role_policy.logs.policy).Statement[0].Effect == "Allow"
      && toset(jsondecode(aws_iam_role_policy.logs.policy).Statement[0].Action) == toset(["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"])
    )
    error_message = "the role may only create log groups and streams and put log events"
  }

  assert {
    condition     = jsondecode(aws_iam_role_policy.logs.policy).Statement[0].Resource == "arn:aws:logs:*:123456789012:log-group:/aws/lambda/us-east-1.acme-internal-sign-in:*"
    error_message = "the role may write only the function's own log groups, /aws/lambda/us-east-1.<name>, in any region"
  }
}

run "function_settings" {
  command = plan

  assert {
    condition     = aws_lambda_function.this.function_name == "acme-internal-sign-in" && aws_lambda_function.this.role == "arn:aws:iam::123456789012:role/acme-internal-sign-in"
    error_message = "the function must be named name and run as its role"
  }

  assert {
    condition     = aws_lambda_function.this.runtime == "nodejs24.x" && aws_lambda_function.this.handler == "index.handler"
    error_message = "the function must run index.handler on nodejs24.x"
  }

  assert {
    condition     = aws_lambda_function.this.architectures == tolist(["x86_64"]) && aws_lambda_function.this.memory_size == 128 && aws_lambda_function.this.timeout == 5
    error_message = "Lambda@Edge on viewer request: x86_64, at most 128 MB and 5 seconds"
  }

  assert {
    condition     = aws_lambda_function.this.publish == true
    error_message = "every change must publish a numbered version: CloudFront refuses $LATEST"
  }

  assert {
    condition     = length(aws_lambda_function.this.environment) == 0
    error_message = "Lambda@Edge has no environment variables: the settings travel in config.json"
  }

  assert {
    condition     = aws_lambda_function.this.filename == data.archive_file.package.output_path && aws_lambda_function.this.source_code_hash == "47DEQpj8HBSa+/TImW+5JCeuQeRkm5NMpJWZG3hSuFU="
    error_message = "the function must deploy the package, and its hash must track the package's"
  }

  assert {
    condition     = aws_lambda_function.this.tags["Component"] == "sign-in-function" && aws_lambda_function.this.tags["Name"] == "acme-internal-sign-in"
    error_message = "the function must be tagged Component and Name"
  }

  assert {
    condition     = output.qualified_arn == "arn:aws:lambda:us-east-1:123456789012:function:acme-internal-sign-in:1"
    error_message = "qualified_arn must be the published version's ARN"
  }

  assert {
    condition = (
      output.client_id == "1example23456789"
      && output.function_name == "acme-internal-sign-in"
      && output.role_arn == "arn:aws:iam::123456789012:role/acme-internal-sign-in"
    )
    error_message = "client_id, function_name and role_arn must come from the client, the function and the role"
  }
}

run "package_holds_the_sources_and_config" {
  command = plan

  assert {
    condition     = data.archive_file.package.output_path == "${path.root}/.terraform/sign-in-function/acme-internal-sign-in.zip"
    error_message = "Build the ZIP under the caller's .terraform directory, outside the installed module."
  }

  assert {
    condition     = data.archive_file.package.type == "zip"
    error_message = "the package must be a zip"
  }

  assert {
    condition = toset([for s in data.archive_file.package.source : s.filename]) == toset([
      "index.mjs", "handler.mjs", "jwt.mjs", "cookies.mjs", "pkce.mjs", "paths.mjs", "config.json",
    ])
    error_message = "the package must hold the six modules and config.json, and no test file"
  }

  assert {
    condition     = one([for s in data.archive_file.package.source : s.content if s.filename == "handler.mjs"]) == file("function/handler.mjs")
    error_message = "each module must be packaged as it is in function/"
  }

  assert {
    condition     = one([for s in data.archive_file.package.source : s.content if s.filename == "config.json"]) == output.config
    error_message = "config.json in the package must be the config output"
  }
}

run "config" {
  command = plan

  assert {
    condition = jsondecode(output.config) == {
      region       = "us-east-1"
      userPoolId   = "us-east-1_AbCdEfGhI"
      clientId     = "1example23456789"
      issuer       = "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_AbCdEfGhI"
      signInDomain = "sign-in.example.com"
      siteDomain   = "internal.example.com"
      group        = "acme-internal"
      mirrors = {
        paperwork = ["documents/formation/", "documents/compliance/"]
      }
    }
    error_message = "config must hold exactly the keys handler.mjs reads, with the site's values"
  }
}

run "config_without_mirrors" {
  command = plan

  variables {
    mirrors = {}
  }

  assert {
    condition     = jsondecode(output.config).mirrors == {}
    error_message = "with no mirrors, config.mirrors must be an empty object"
  }
}

run "rejects_a_root_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["/"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_an_empty_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = [""]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_folder_without_a_trailing_slash" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["documents/formation"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_parent_segment" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["documents/../finance/"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_dot_segment" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["./documents/"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_wildcard_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["documents/*/"]
    }
  }

  expect_failures = [var.mirrors]
}

# Only letters, digits, `.`, `_` and `-`, as distribution allows: other
# punctuation is refused even where CloudFront wouldn't read it as a wildcard.
run "rejects_a_folder_with_other_punctuation" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["docs+x/"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_overlapping_folders" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["documents/", "documents/formation/"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_repeated_folder" {
  command = plan

  variables {
    mirrors = {
      paperwork = ["documents/formation/", "documents/formation/"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_mirror_without_folders" {
  command = plan

  variables {
    mirrors = {
      paperwork = []
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_bad_mirror_key" {
  command = plan

  variables {
    mirrors = {
      Paper_Work = ["documents/formation/"]
    }
  }

  expect_failures = [var.mirrors]
}

run "rejects_a_bad_group" {
  command = plan

  variables {
    group = "Acme Internal"
  }

  expect_failures = [var.group]
}

run "rejects_a_bad_name" {
  command = plan

  variables {
    name = "Acme_Internal"
  }

  expect_failures = [var.name]
}

run "accepts_a_64_character_name" {
  command = plan

  variables {
    # 64 characters: the longest a Lambda function or IAM role name may be.
    name = "acme-internal-sign-in-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }

  assert {
    condition     = length(aws_lambda_function.this.function_name) == 64 && aws_iam_role.this.name == aws_lambda_function.this.function_name
    error_message = "a 64-character name must name the function and the role"
  }
}

run "rejects_a_long_name" {
  command = plan

  variables {
    # 65 characters: one more than a Lambda function or IAM role name may have.
    name = "acme-internal-sign-in-aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"
  }

  assert {
    condition     = length(var.name) == 65
    error_message = "this run must test a 65-character name"
  }

  expect_failures = [var.name]
}

run "rejects_an_issuer_of_another_pool" {
  command = plan

  variables {
    issuer = "https://cognito-idp.us-east-1.amazonaws.com/us-east-1_ZyXwVuTsR"
  }

  expect_failures = [var.issuer]
}

run "rejects_a_pool_in_another_region" {
  command = plan

  variables {
    user_pool_id = "eu-west-1_AbCdEfGhI"
    issuer       = "https://cognito-idp.eu-west-1.amazonaws.com/eu-west-1_AbCdEfGhI"
  }

  # issuer's validation refers to user_pool_id, so Terraform skips it once
  # user_pool_id fails.
  expect_failures = [var.user_pool_id]
}

run "rejects_an_issuer_in_another_region" {
  command = plan

  variables {
    issuer = "https://cognito-idp.eu-west-1.amazonaws.com/us-east-1_AbCdEfGhI"
  }

  expect_failures = [var.issuer]
}

run "rejects_a_bad_site_domain" {
  command = plan

  variables {
    site_domain = "https://internal.example.com/"
  }

  expect_failures = [var.site_domain]
}

run "rejects_an_out_of_range_id_token" {
  command = plan

  variables {
    id_token_minutes = 4
  }

  expect_failures = [var.id_token_minutes]
}

run "rejects_an_out_of_range_refresh_token" {
  command = plan

  variables {
    refresh_token_hours = 0
  }

  expect_failures = [var.refresh_token_hours]
}

run "accepts_an_id_token_as_long_as_the_refresh_token" {
  command = plan

  variables {
    id_token_minutes    = 60
    refresh_token_hours = 1
  }

  assert {
    condition     = aws_cognito_user_pool_client.this.id_token_validity == 60 && aws_cognito_user_pool_client.this.refresh_token_validity == 1
    error_message = "an ID token may last exactly as long as the refresh token"
  }
}

run "rejects_an_id_token_that_outlives_the_refresh_token" {
  command = plan

  variables {
    id_token_minutes    = 61
    refresh_token_hours = 1
  }

  expect_failures = [var.id_token_minutes]
}

run "refuses_other_regions" {
  command = plan

  providers = {
    aws     = aws.wrong_region
    archive = archive
  }

  # The function depends on the client (through config.json), so only the
  # client's precondition is evaluated once that one fails.
  expect_failures = [aws_cognito_user_pool_client.this]
}
