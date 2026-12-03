output "service_accounts" {
  description = "Pipeline service accounts keyed by repository role."
  value = {
    for k, sa in google_service_account.pipeline : k => {
      email = sa.email
      name  = sa.name
    }
  }
}