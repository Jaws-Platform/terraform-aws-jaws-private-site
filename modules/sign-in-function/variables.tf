variable "name" {
  description = "Name of the function, its role and its app client, in kebab-case and at most 64 characters, for example `acme-internal-sign-in`."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.name)) && length(var.name) <= 64
    error_message = "name must be kebab-case (lowercase letters, digits and single hyphens) and at most 64 characters, the longest name a Lambda function or an IAM role may have, for example `acme-internal-sign-in`."
  }
}

variable "user_pool_id" {
  description = "ID of the Cognito user pool the site signs in against (output `user_pool_id` of `user-pool`), in `us-east-1`."
  type        = string

  validation {
    condition     = can(regex("^us-east-1_[0-9A-Za-z]+$", var.user_pool_id))
    error_message = "user_pool_id must be the ID of a user pool in us-east-1, for example `us-east-1_AbCdEfGhI`."
  }
}

variable "issuer" {
  description = "Token issuer URL of the user pool (output `issuer` of `user-pool`): `https://cognito-idp.us-east-1.amazonaws.com/<user_pool_id>`. The function accepts only ID tokens whose `iss` is exactly this."
  type        = string

  validation {
    condition     = var.issuer == "https://cognito-idp.us-east-1.amazonaws.com/${var.user_pool_id}"
    error_message = "issuer must be the user pool's issuer, `https://cognito-idp.us-east-1.amazonaws.com/<user_pool_id>`, with the same pool as user_pool_id (output `issuer` of `user-pool`)."
  }
}

variable "sign_in_domain" {
  description = "The user pool's sign-in (managed login) domain (output `sign_in_domain` of `user-pool`), for example `sign-in.example.com`. The function sends viewers there to sign in and trades codes for tokens there."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.sign_in_domain))
    error_message = "sign_in_domain must be a lowercase FQDN without a scheme or a trailing dot (e.g. `sign-in.example.com`)."
  }
}

variable "site_domain" {
  description = "FQDN the site is served on, for example `internal.example.com`. The app client's callback is `https://<site_domain>/_auth/callback` and its sign-out URL `https://<site_domain>/`."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.site_domain))
    error_message = "site_domain must be a lowercase FQDN without a scheme or a trailing dot (e.g. `internal.example.com`)."
  }
}

variable "group" {
  description = "The user pool group whose members may read the site, in kebab-case (one of `user-pool`'s `group_names`). An ID token without it in `cognito:groups` is refused."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.group)) && length(var.group) <= 128
    error_message = "group must be kebab-case (lowercase letters, digits and single hyphens), at most 128 characters, as user-pool's group names are."
  }
}

variable "mirrors" {
  description = <<-EOT
    The granted folders of other private buckets that the site serves, keyed by the mirror's project key (kebab-case): the same keys and folders as `distribution`'s `mirrors`, without the bucket. Each folder is a key prefix ending in `/`, for example `documents/formation/`. The function serves `/files/<key>/<folder>…` from that mirror, with the `/files/<key>` prefix stripped, and every other path from the site.
  EOT
  type        = map(list(string))
  default     = {}
  nullable    = false

  validation {
    condition     = alltrue([for key in keys(var.mirrors) : can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", key))])
    error_message = "Each key of mirrors must be the mirror's project key in kebab-case: lowercase letters, digits and single hyphens, for example `paperwork`."
  }

  validation {
    condition     = alltrue([for folders in values(var.mirrors) : length(folders) > 0])
    error_message = "Each mirror must grant at least one folder; leave out a mirror that grants none."
  }

  # The same rule as distribution's, which routes these folders: segments of
  # ASCII letters, digits, `.`, `_` and `-` only. The function strips
  # /files/<key> from any path under a folder, so a root or empty folder would
  # widen what it sends to the mirror, and a `.` or `..` segment would escape
  # the folder.
  validation {
    condition = alltrue(flatten([
      for folders in values(var.mirrors) : [
        for folder in folders :
        can(regex("^([A-Za-z0-9._-]+/)+$", folder))
        && !contains(split("/", folder), "..")
        && !contains(split("/", folder), ".")
      ]
    ]))
    error_message = "Each folder must be a key prefix ending in `/`, for example `documents/formation/`: not the bucket's root, no leading `/`, no empty, `.` or `..` segment, and only ASCII letters, digits, `.`, `_` and `-` in each segment (so no `*` or `?`, which CloudFront treats as wildcards, and no spaces or other punctuation)."
  }

  validation {
    condition = alltrue(flatten([
      for folders in values(var.mirrors) : [
        for i, a in folders : [
          for j, b in folders : i == j || !startswith(a, b)
        ]
      ]
    ]))
    error_message = "No two folders of one mirror may overlap or repeat: grant either `documents/` or `documents/formation/`, not both."
  }
}

variable "id_token_minutes" {
  description = "How long an ID token (and an access token) lasts, in minutes: 5 to 1440, as Cognito allows, and no longer than the refresh token (`refresh_token_hours` × 60). The function verifies the ID token offline, so a user removed from the pool or the group keeps access until theirs expires."
  type        = number
  default     = 60
  nullable    = false

  validation {
    condition     = floor(var.id_token_minutes) == var.id_token_minutes && var.id_token_minutes >= 5 && var.id_token_minutes <= 1440
    error_message = "id_token_minutes must be a whole number of minutes from 5 to 1440 (Cognito's range for ID tokens)."
  }

  # Cognito's console refuses ID and access tokens that outlive the refresh
  # token; checking here fails the plan rather than the apply.
  validation {
    condition     = var.id_token_minutes <= var.refresh_token_hours * 60
    error_message = "id_token_minutes must be at most refresh_token_hours × 60: the ID and access tokens can't outlive the refresh token. Shorten id_token_minutes or lengthen refresh_token_hours."
  }
}

variable "refresh_token_hours" {
  description = "How long a refresh token lasts, in hours: 1 to 87600, as Cognito allows. A session ends when it expires. The session cookies last 12 hours whatever this is, so a longer refresh token doesn't make a session longer."
  type        = number
  default     = 12
  nullable    = false

  validation {
    condition     = floor(var.refresh_token_hours) == var.refresh_token_hours && var.refresh_token_hours >= 1 && var.refresh_token_hours <= 87600
    error_message = "refresh_token_hours must be a whole number of hours from 1 to 87600 (Cognito's range for refresh tokens: 60 minutes to 10 years)."
  }
}
