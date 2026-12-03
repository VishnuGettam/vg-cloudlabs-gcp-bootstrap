locals {
  project_bindings = merge([
    for k, v in var.sa_roles : {
      for r in v.project_roles : "${k}|${r}" => { sa = k, role = r }
    }
  ]...)

  folder_bindings = merge([
    for k, v in var.sa_roles : {
      for r in v.folder_roles : "${k}|${r}" => { sa = k, role = r }
    }
  ]...)
}

resource "google_folder_iam_member" "pipeline" {
  for_each = local.folder_bindings

  folder = var.folder_id
  role   = each.value.role
  member = "serviceAccount:${google_service_account.pipeline[each.value.sa].email}"
}

resource "google_project_iam_member" "pipeline" {
  for_each = local.project_bindings

  project = var.project_id
  role    = each.value.role
  member  = "serviceAccount:${google_service_account.pipeline[each.value.sa].email}"
}

resource "google_storage_bucket_iam_member" "state_prefix" {
  for_each = var.sa_roles

  bucket = var.state_bucket_name
  role   = "roles/storage.objectAdmin"
  member = "serviceAccount:${google_service_account.pipeline[each.key].email}"

  condition {
    title       = "state-prefix-${each.key}"
    description = "Only this repo's state prefix"
    expression  = <<-EOT
      resource.name.startsWith("projects/_/buckets/${var.state_bucket_name}/objects/${each.value.state_prefix}") ||
      resource.name == "projects/_/buckets/${var.state_bucket_name}"
    EOT
  }
}