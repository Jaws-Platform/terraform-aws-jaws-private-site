output "distribution_id" {
  description = "CloudFront distribution ID (use for `aws cloudfront create-invalidation`)."
  value       = aws_cloudfront_distribution.this.id
}

output "distribution_arn" {
  description = "CloudFront distribution ARN: the `AWS:SourceArn` that the site's and each mirror's bucket policy name as their reader."
  value       = aws_cloudfront_distribution.this.arn
}

output "url" {
  description = "Public URL of the site (`https://<domain_name>`)."
  value       = "https://${var.domain_name}"
}

output "mirror_path_prefixes" {
  description = "Each mirror's key mapped to the path prefix it is served under, `/files/<key>/`. The edge function strips it from a mirror's requests, so its configuration uses the same map."
  value       = local.mirror_path_prefixes
}

output "mirror_path_patterns" {
  description = "The path pattern of every mirror behavior, `/files/<key>/<folder>*`, sorted as the behaviors are: the paths routed to a mirror. The sign-in function's folders and each mirror's grants must give the same list."
  value       = local.mirror_path_patterns
}

output "viewer_request_lambda_arn" {
  description = "The function version every behavior runs on viewer request: the same `viewer_request_lambda_arn` that each behavior's Lambda@Edge association is given. A configuration can check against it which sign-in function guards the site."
  value       = var.viewer_request_lambda_arn
}
