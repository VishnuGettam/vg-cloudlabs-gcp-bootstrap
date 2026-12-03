output "state_bucket_name" {
  description = "Name of the externally managed GCS bucket used for Terraform state (managed by this root)."
  value       = google_storage_bucket.tfstate.name
}
