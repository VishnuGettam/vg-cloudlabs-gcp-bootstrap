output "workload_identity_provider" {
  description = "Full provider name for google-github-actions/auth."
  value       = google_iam_workload_identity_pool_provider.github.name
}

output "github_actions_config" {
  description = "Per-repo values for GitHub repository variables."
  value = {
    for sa_key, repos in var.github_repositories : sa_key => {
      repositories               = repos
      service_account            = local.service_accounts[sa_key].email
      workload_identity_provider = google_iam_workload_identity_pool_provider.github.name
    }
  }
}