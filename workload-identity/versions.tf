terraform {

  # Allows 1.17.3 and any newer 1.x releases, preventing breaking 2.0 changes
  required_version = "~> 1.16"

  required_providers {
    google = {
      source  = "hashicorp/google"
      version = "~> 8.0"
    }
  }
}
