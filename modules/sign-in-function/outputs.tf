output "qualified_arn" {
  description = "ARN of the function's latest published version, for `distribution`'s `viewer_request_lambda_arn`. It changes whenever the package does."
  value       = aws_lambda_function.this.qualified_arn
}

output "client_id" {
  description = "ID of the site's Cognito app client (public, authorization code grant with PKCE)."
  value       = aws_cognito_user_pool_client.this.id
}

output "function_name" {
  description = "Name of the Lambda@Edge function, `name`. Its logs are in `/aws/lambda/us-east-1.<function_name>`, in each region that served a request."
  value       = aws_lambda_function.this.function_name
}

output "role_arn" {
  description = "ARN of the function's execution role."
  value       = aws_iam_role.this.arn
}

output "config" {
  description = "The rendered `config.json` packaged beside the function's code: the pool, the client, the domains, the group and the mirrors' folders. It holds no secret."
  value       = local.config
}
