data "terraform_remote_state" "service_accounts" {
  backend = "gcs"
  config = {
    bucket = var.state_bucket_name
    prefix = "terraform/bootstrap/service-accounts"
  }
}

locals {
  service_accounts = data.terraform_remote_state.service_accounts.outputs.service_accounts

  wif_bindings = merge([
    for sa_key, repos in var.github_repositories : {
      for repo in repos : "${sa_key}|${repo}" => {
        sa_name = local.service_accounts[sa_key].name
        member  = "principalSet://iam.googleapis.com/${google_iam_workload_identity_pool.github.name}/attribute.repository/${repo}"
      }
    }
  ]...)
}