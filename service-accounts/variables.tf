# Phase 1: Create service accounts for each repository in the project. These service accounts will be used by the CI/CD pipelines to deploy resources to GCP.
variable "project_id" {
  description = "Google Cloud project where the Terraform service accounts are created."
  type        = string

  validation {
    condition     = length(var.project_id) > 5 && length(var.project_id) < 31
    error_message = "project_id must be a valid Google Cloud project ID."
  }
}

variable "region" {
  description = "Default region for the Google provider. Used for resources that require a region."
  type        = string

}

variable "labels" {
  description = "Common labels applied to every resource via provider default_labels."
  type        = map(string)
}


variable "service_accounts" {
  description = "Pipeline service accounts, one per repository."
  type = map(object({
    account_id   = string
    display_name = string
    description  = string
  }))

  validation {
    condition     = alltrue([for sa in values(var.service_accounts) : can(regex("^[a-z][a-z0-9-]{4,28}[a-z0-9]$", sa.account_id))])
    error_message = "account_id must be 6-30 chars, lowercase letters, digits and hyphens, starting with a letter."
  }
}



# Phase 2: Create IAM bindings for each service account to grant them the necessary permissions to deploy resources in the project.
variable "folder_id" {
  description = "Folder that scopes all non-project grants, e.g. folders/123456789012."
  type        = string

  validation {
    condition     = can(regex("^folders/[0-9]+$", var.folder_id))
    error_message = "folder_id must look like folders/<number>."
  }
}

variable "sa_roles" {
  description = "Roles per pipeline SA, keyed like service_accounts."
  type = map(object({
    project_roles = list(string)
    folder_roles  = list(string)
    state_prefix  = string
  }))

  validation {
    condition     = alltrue([for k in keys(var.sa_roles) : contains(keys(var.service_accounts), k)])
    error_message = "Every sa_roles key must match a key in service_accounts."
  }
}

variable "state_bucket_name" {
  description = "Shared Terraform state bucket that holds every repo's state prefix."
  type        = string
}