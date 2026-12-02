variable "name" {
  description = "Name of the user pool, in kebab-case, for example `acme-platform`."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", var.name))
    error_message = "name must be kebab-case (lowercase letters, digits and single hyphens)."
  }
}

variable "domain_name" {
  description = "FQDN of the sign-in (managed login) domain, for example `sign-in.example.com`. An ACM certificate is issued for exactly this name. Cognito requires an A record at its parent domain (for example `example.com`)."
  type        = string

  validation {
    condition     = can(regex("^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\\.)+[a-z]{2,63}$", var.domain_name))
    error_message = "domain_name must be a lowercase FQDN without a trailing dot (e.g. `sign-in.example.com`)."
  }
}

variable "zone_id" {
  description = "Route 53 hosted zone ID that holds `domain_name`: the certificate validation and alias records are created there."
  type        = string
}

variable "users" {
  description = "Users to create, keyed by user name (1-128 characters of `A-Z a-z 0-9 + = , . @ _ -`). Cognito emails each an invitation with a temporary password. At least one user, and no two with the same email."
  type = map(object({
    email = string
  }))

  validation {
    condition     = length(var.users) >= 1
    error_message = "users must contain at least one user."
  }

  validation {
    condition     = alltrue([for k in keys(var.users) : can(regex("^[A-Za-z0-9+=,.@_-]{1,128}$", k))])
    error_message = "User names must be 1-128 characters of A-Z a-z 0-9 + = , . @ _ -."
  }

  validation {
    condition     = length(distinct([for u in var.users : lower(u.email)])) == length(var.users)
    error_message = "No two users may have the same email (compared case-insensitively)."
  }
}

variable "groups" {
  description = "Groups to create, one per private site: group name (kebab-case) to the user names that belong to it. Every member must be a key of `users`."
  type        = map(list(string))
  default     = {}

  validation {
    condition     = alltrue([for g in keys(var.groups) : can(regex("^[a-z0-9]+(-[a-z0-9]+)*$", g))])
    error_message = "Group names must be kebab-case (lowercase letters, digits and single hyphens)."
  }

  validation {
    condition     = alltrue([for members in values(var.groups) : alltrue([for m in members : contains(keys(var.users), m)])])
    error_message = "Every group member must be a key of users."
  }
}
