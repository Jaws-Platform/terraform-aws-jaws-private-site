# The root checks what only it can see: the names it composes, and the site's
# domain against the pool's. Every other input passes to a submodule whose own
# validation names the problem.

variable "name_root" {
  description = "Prefix of every name, in kebab-case, for example `acme`: usually the organisation's name, so that the bucket's name is unique among all S3 buckets. The bucket is `<name_root>-<project>`, and the function, its role and its app client are `<name_root>-<project>-sign-in`."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.name_root))
    error_message = "name_root must be kebab-case: lowercase letters, digits and single hyphens (e.g. `acme`)."
  }

  validation {
    condition     = length("${var.name_root}-${var.project}-sign-in") <= 64
    error_message = "name_root and project are too long: the sign-in function, its role and its app client are named `<name_root>-<project>-sign-in`, which Lambda and IAM cap at 64 characters, so `<name_root>-<project>` must be at most 56."
  }
}

variable "project" {
  description = "Project name in kebab-case, for example `internal`. The bucket is `<name_root>-<project>`."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.project))
    error_message = "project must be kebab-case: lowercase letters, digits and single hyphens (e.g. `internal`)."
  }
}

variable "domain_name" {
  description = "FQDN the site is served on, for example `internal.example.com`. It gets an ACM certificate and alias records, and the app client's callback is `https://<domain_name>/_auth/callback`. It can't be the user pool's sign-in domain."
  type        = string

  validation {
    condition     = var.domain_name != var.user_pool.sign_in_domain
    error_message = "domain_name must not be the user pool's sign-in domain (user_pool.sign_in_domain): the site and Cognito's managed login each need their own name, certificate and alias records. Serve the site on another name, for example `internal.example.com`."
  }
}

variable "zone_id" {
  description = "Route 53 hosted zone ID that contains `domain_name`: the certificate's validation record and the site's alias records are created in it."
  type        = string
}

variable "admin_principal_arns" {
  description = "Principals that may do anything with the site's bucket: read every object, write anywhere and change the bucket's configuration. **The role that applies this module must be one of them**, or it can't change the bucket's policy again. Exact IAM user or role ARNs (see `site-bucket`)."
  type        = list(string)
}

variable "writer_principal_arns" {
  description = "Principals that may write the site under `prod/`, typically the role the site's sync job assumes. Exact IAM user or role ARNs (see `site-bucket`)."
  type        = list(string)
}

variable "publisher_reads_prod" {
  description = "Permit the configured writers to read existing content under prod/ when their IAM policies allow it, for publishers that verify object bytes."
  type        = bool
  default     = false
  nullable    = false
}

variable "user_pool" {
  description = "The Cognito user pool the site signs in against, in `us-east-1`: the `user_pool_id`, `issuer` and `sign_in_domain` outputs of `user-pool`."
  type = object({
    id             = string
    issuer         = string
    sign_in_domain = string
  })
  nullable = false
}

variable "group" {
  description = "The user pool group whose members may read the site, in kebab-case: one of `user-pool`'s `group_names`. A user outside it is refused even with a valid sign-in."
  type        = string
}

variable "mirrors" {
  description = <<-EOT
    Other private buckets whose granted folders the site serves, keyed by the mirror's project key (kebab-case). Each folder is a key prefix ending in `/`, for example `documents/formation/`, served at `/files/<key>/<folder>`. The same map feeds the distribution's routes and the sign-in function's configuration, so the two always agree. Each mirror's bucket must grant the distribution those folders: see the `mirror_readers` output. The rules for keys and folders are `distribution`'s, and each `<name_root>-<project>/files/<key>` must fit in 64 characters, the name of the mirror's origin access control.
  EOT
  type = map(object({
    bucket_regional_domain_name = string
    folders                     = list(string)
  }))
  default  = {}
  nullable = false

  validation {
    condition     = alltrue([for key in keys(var.mirrors) : length("${var.name_root}-${var.project}/files/${key}") <= 64])
    error_message = "A mirror's key is too long with name_root and project: the distribution names each mirror's origin access control `<name_root>-<project>/files/<key>`, which CloudFront caps at 64 characters. Shorten the mirror's key, name_root or project."
  }
}

variable "id_token_minutes" {
  description = "How long an ID token (and an access token) lasts, in minutes: 5 to 1440, and at most `refresh_token_hours` × 60. A user removed from the pool or the group keeps access until theirs expires."
  type        = number
  default     = 60
  nullable    = false
}

variable "refresh_token_hours" {
  description = "How long a refresh token lasts, in hours: 1 to 87600. The session cookies last 12 hours whatever this is."
  type        = number
  default     = 12
  nullable    = false
}
