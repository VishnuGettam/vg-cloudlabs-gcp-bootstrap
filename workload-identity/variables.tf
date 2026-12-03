variable "project_id" {
  description = "Google Cloud project where Workload Identity Federation is configured."
  type        = string
}

variable "state_bucket_name" {
  description = "GCS bucket containing the service-account Terraform state."
  type        = string
}

variable "github_owner" {
  description = "GitHub user or organization allowed by the WIF provider."
  type        = string

  validation {
    condition     = length(trimspace(var.github_owner)) > 0
    error_message = "github_owner must not be empty."
  }
}


variable "labels" {
  description = "Common labels applied to every resource via provider default_labels."
  type        = map(string)
}


variable "github_repositories" {
  description = "GitHub repos (owner/repo) allowed to impersonate each pipeline SA. Keys must match the service_accounts keys."
  type        = map(set(string))

  validation {
    condition = alltrue(flatten([
      for repos in values(var.github_repositories) : [for r in repos : can(regex("^[^/]+/[^/]+$", r))]
    ]))
    error_message = "Each repository must use the owner/repository format."
  }
}