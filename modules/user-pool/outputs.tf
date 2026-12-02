output "user_pool_id" {
  description = "ID of the user pool."
  value       = aws_cognito_user_pool.this.id
}

output "user_pool_arn" {
  description = "ARN of the user pool."
  value       = aws_cognito_user_pool.this.arn
}

output "issuer" {
  description = "Token issuer URL of the pool (the `iss` claim): `https://cognito-idp.us-east-1.amazonaws.com/<id>`."
  value       = "https://cognito-idp.us-east-1.amazonaws.com/${aws_cognito_user_pool.this.id}"
}

output "sign_in_domain" {
  description = "The sign-in domain, `domain_name`."
  value       = aws_cognito_user_pool_domain.this.domain
}

output "group_names" {
  description = "Names of the groups, one per private site."
  value       = sort(keys(aws_cognito_user_group.this))
}
