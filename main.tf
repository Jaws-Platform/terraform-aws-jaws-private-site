# One private site: its bucket, its sign-in function and its distribution.
#
# There is no cycle between the bucket and the distribution: Terraform links
# a module's inputs and outputs one by one, not the module as a whole. The
# distribution takes the bucket's name and domain, which the bucket itself
# gives, and the bucket's policy takes the distribution's ARN.

locals {
  # The values one module takes from another. They are locals so that the
  # tests can check the wiring: terraform test can't read a nested module's
  # resources.
  bucket_readers            = [module.distribution.distribution_arn]
  viewer_request_lambda_arn = module.sign_in_function.qualified_arn

  # One map feeds both the function and the distribution, so the folders the
  # function serves from a mirror are always the folders the distribution
  # routes to it.
  function_mirrors = tomap({ for key, mirror in var.mirrors : key => mirror.folders })
}

module "site_bucket" {
  source = "./modules/site-bucket"

  name_root = var.name_root
  project   = var.project

  admin_principal_arns     = var.admin_principal_arns
  writer_principal_arns    = var.writer_principal_arns
  reader_distribution_arns = local.bucket_readers
}

module "sign_in_function" {
  source = "./modules/sign-in-function"

  name = "${var.name_root}-${var.project}-sign-in"

  user_pool_id   = var.user_pool.id
  issuer         = var.user_pool.issuer
  sign_in_domain = var.user_pool.sign_in_domain

  site_domain = var.domain_name
  group       = var.group
  mirrors     = local.function_mirrors

  id_token_minutes    = var.id_token_minutes
  refresh_token_hours = var.refresh_token_hours
}

module "distribution" {
  source = "./modules/distribution"

  bucket_name                 = module.site_bucket.name
  bucket_regional_domain_name = module.site_bucket.regional_domain_name
  domain_name                 = var.domain_name
  zone_id                     = var.zone_id
  viewer_request_lambda_arn   = local.viewer_request_lambda_arn
  mirrors                     = var.mirrors
}
