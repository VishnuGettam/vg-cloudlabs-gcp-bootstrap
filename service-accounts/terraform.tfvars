# Phase 1

project_id = "alpha-dev-514516"
region     = "europe-west2"

labels = {
  managed_by  = "terraform"
  environment = "dev"
  owner       = "cloudlabs"
}


service_accounts = {
  bootstrap = {
    account_id   = "svc-tf-bootstrap"
    display_name = "Terraform Bootstrap"
    description  = "Federated identity used by the vg-cloudlabs-gcp-bootstrap repository."
  }
  identity = {
    account_id   = "svc-iam-grp-creator"
    display_name = "Terraform Cloud Identity"
    description  = "Federated identity used by the vg-cloudlabs-gcp-identity repository."
  }
  access = {
    account_id   = "svc-iam-acl-grantor"
    display_name = "Terraform IAM Access"
    description  = "Federated identity used by the vg-cloudlabs-gcp-access repository."
  }
}

# Phase 2

folder_id         = "folders/825808304433"
state_bucket_name = "alpha-dev-514516-tfstate-euw2"

sa_roles = {
  bootstrap = {
    project_roles = [
      "roles/iam.serviceAccountAdmin",
      "roles/resourcemanager.projectIamAdmin",
      "roles/serviceusage.serviceUsageAdmin",
      "roles/iam.workloadIdentityPoolAdmin",
      "roles/storage.admin",
    ]
    folder_roles = ["roles/resourcemanager.folderIamAdmin"]
    state_prefix = "terraform/bootstrap/"
  }
  identity = {
    project_roles = ["roles/serviceusage.serviceUsageConsumer"]
    folder_roles  = []
    state_prefix  = "terraform/identity/"
  }
  access = {
    project_roles = []
    folder_roles = [
      "roles/resourcemanager.folderIamAdmin",
      "roles/resourcemanager.projectIamAdmin",
    ]
    state_prefix = "terraform/access/"
  }
}