output "bucket_name" {
  description = "Name of the site's bucket, `<name_root>-<project>`. The site's sync job writes under its `prod/`."
  value       = module.site_bucket.name
}

output "distribution_id" {
  description = "CloudFront distribution ID (use for `aws cloudfront create-invalidation`)."
  value       = module.distribution.distribution_id
}

output "distribution_arn" {
  description = "CloudFront distribution ARN: the `AWS:SourceArn` that the site's and each mirror's bucket policy name as their reader."
  value       = module.distribution.distribution_arn
}

output "url" {
  description = "URL of the site (`https://<domain_name>`)."
  value       = module.distribution.url
}

output "client_id" {
  description = "ID of the site's Cognito app client (public, authorization code grant with PKCE)."
  value       = module.sign_in_function.client_id
}

output "function_qualified_arn" {
  description = "ARN of the sign-in function's published version, which the distribution runs on viewer request."
  value       = module.sign_in_function.qualified_arn
}

output "mirror_readers" {
  description = "One entry per mirror, keyed like `mirrors`: what that mirror's bucket must grant this site. Each entry is exactly one element of jaws-foundation `private-bucket`'s `cloudfront_readers`, `{ distribution_arn, prefixes }`, with the mirror's folders as `prefixes`."
  value = tomap({
    for key, mirror in var.mirrors : key => {
      distribution_arn = module.distribution.distribution_arn
      prefixes         = mirror.folders
    }
  })
}
