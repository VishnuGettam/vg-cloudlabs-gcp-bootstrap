variable "project_id" {
  description = "Google Cloud project that hosts the Terraform state bucket and required APIs."
  type        = string

  validation {
    condition     = length(var.project_id) > 5 && length(var.project_id) < 31
    error_message = "project_id must be a valid Google Cloud project ID."
  }
}

variable "region" {
  description = "Region for the Terraform state bucket."
  type        = string
 
}

variable "state_bucket_name" {
  description = "GCS bucket for Terraform state: <project_id>-tfstate-<region>, e.g. alpha-dev-514516-tfstate-euw2"
  type        = string

  validation {
    condition = (
      length(var.state_bucket_name) <= 63 &&
      can(regex("^alpha-(dev|qa|prod)(-[0-9]+)?-tfstate-[a-z0-9]+$", var.state_bucket_name)) &&
      startswith(var.state_bucket_name, "${var.project_id}-tfstate-")
    )
    error_message = "Bucket name must be <project_id>-tfstate-<region>, e.g. alpha-dev-514516-tfstate-euw2 (lowercase, max 63 chars)."
  }
}

variable "state_bucket_location" {
  description = "Location for the state bucket . Immutable after creation."
  type        = string
  
}

variable "labels" {
  description = "Common labels applied to every resource via provider default_labels."
  type        = map(string) 
}

variable "required_apis" {
  description = "List of required APIs to enable in the project."
  type        = set(string)   
}
     