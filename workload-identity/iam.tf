resource "google_service_account_iam_member" "wif_user" {
  for_each = local.wif_bindings

  service_account_id = each.value.sa_name
  role               = "roles/iam.workloadIdentityUser"
  member             = each.value.member
}