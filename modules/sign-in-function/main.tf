data "aws_region" "current" {}

data "aws_caller_identity" "current" {}

locals {
  component = "sign-in-function"

  region_ok      = data.aws_region.current.region == "us-east-1"
  region_message = "sign-in-function must be deployed in us-east-1 (Lambda@Edge functions and the user pool live there); the current region is ${data.aws_region.current.region}."

  tags = {
    Component = local.component
    Name      = var.name
  }

  # Lambda@Edge adds the us-east-1. prefix to the default log group's name in
  # every region the function runs in.
  log_group_name = "/aws/lambda/us-east-1.${var.name}"

  # The function's modules: every .mjs in function/ except its tests.
  sources = sort([
    for file in fileset("${path.module}/function", "*.mjs") : file
    if !endswith(file, ".test.mjs")
  ])

  # What index.mjs reads at load: Lambda@Edge has no environment variables.
  # The keys are the ones handler.mjs reads; see its createHandler.
  config = jsonencode({
    region       = data.aws_region.current.region
    userPoolId   = var.user_pool_id
    clientId     = aws_cognito_user_pool_client.this.id
    issuer       = var.issuer
    signInDomain = var.sign_in_domain
    siteDomain   = var.site_domain
    group        = var.group
    mirrors      = var.mirrors
  })
}

# --- App client ------------------------------------------------------------

resource "aws_cognito_user_pool_client" "this" {
  name         = var.name
  user_pool_id = var.user_pool_id

  # Public: the function runs at the edge with no place to keep a secret, so
  # the code exchange is bound to the browser with PKCE instead.
  generate_secret = false

  allowed_oauth_flows_user_pool_client = true
  allowed_oauth_flows                  = ["code"]
  allowed_oauth_scopes                 = ["openid", "email"]
  supported_identity_providers         = ["COGNITO"]
  callback_urls                        = ["https://${var.site_domain}/_auth/callback"]
  logout_urls                          = ["https://${var.site_domain}/"]

  explicit_auth_flows = ["ALLOW_USER_AUTH", "ALLOW_REFRESH_TOKEN_AUTH"]

  id_token_validity      = var.id_token_minutes
  access_token_validity  = var.id_token_minutes
  refresh_token_validity = var.refresh_token_hours

  token_validity_units {
    id_token      = "minutes"
    access_token  = "minutes"
    refresh_token = "hours"
  }

  prevent_user_existence_errors = "ENABLED"
  enable_token_revocation       = true

  # Without a list, a client may write every attribute. ALLOW_USER_AUTH lets a
  # user sign in through this public client with the API and get an access
  # token for UpdateUserAttributes, so email stays out: AWS recommends removing
  # identity attributes from every client's write list. Cognito wants a written
  # attribute to be readable too, hence name in both lists.
  write_attributes = ["name"]
  read_attributes  = ["email", "email_verified", "name"]

  lifecycle {
    precondition {
      condition     = local.region_ok
      error_message = local.region_message
    }
  }
}

# A client created through the API has no managed login style until one is
# applied, and managed login doesn't serve it without one.
resource "aws_cognito_managed_login_branding" "this" {
  user_pool_id = var.user_pool_id
  client_id    = aws_cognito_user_pool_client.this.id

  use_cognito_provided_values = true
}

# --- Execution role --------------------------------------------------------

resource "aws_iam_role" "this" {
  name        = var.name
  description = "Runs the ${var.name} Lambda@Edge sign-in function."

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRole"
      Principal = { Service = ["lambda.amazonaws.com", "edgelambda.amazonaws.com"] }
    }]
  })

  tags = local.tags
}

# Writing its own logs, in whichever region served the request, is all the
# function may do.
resource "aws_iam_role_policy" "logs" {
  name = "logs"
  role = aws_iam_role.this.name

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogGroup", "logs:CreateLogStream", "logs:PutLogEvents"]
      Resource = "arn:aws:logs:*:${data.aws_caller_identity.current.account_id}:log-group:${local.log_group_name}:*"
    }]
  })
}

# --- Package and function --------------------------------------------------

# Built at plan time, under the root module's .terraform directory. The zip
# holds only `source` contents, which the archive provider writes with a zero
# timestamp, so the same sources and config give the same hash on any machine.
data "archive_file" "package" {
  type        = "zip"
  output_path = "${path.root}/.terraform/sign-in-function/${var.name}.zip"

  dynamic "source" {
    for_each = local.sources

    content {
      content  = file("${path.module}/function/${source.value}")
      filename = source.value
    }
  }

  source {
    content  = local.config
    filename = "config.json"
  }
}

resource "aws_lambda_function" "this" {
  function_name = var.name
  description   = "Signs viewers in to ${var.site_domain} (Lambda@Edge, viewer request)."
  role          = aws_iam_role.this.arn

  filename         = data.archive_file.package.output_path
  source_code_hash = data.archive_file.package.output_base64sha256

  runtime       = "nodejs24.x"
  handler       = "index.handler"
  architectures = ["x86_64"]

  # Lambda@Edge's limits for a viewer-request function.
  memory_size = 128
  timeout     = 5

  # CloudFront runs a numbered version, never $LATEST.
  publish = true

  tags = local.tags

  # The role can write logs before the function can first run.
  depends_on = [aws_iam_role_policy.logs]

  lifecycle {
    # A replacement (a new name) must exist before the old function goes: the
    # old one can't be deleted while a distribution still runs it, so deleting
    # it first would fail before the distribution could move.
    create_before_destroy = true

    precondition {
      condition     = local.region_ok
      error_message = local.region_message
    }
  }
}
