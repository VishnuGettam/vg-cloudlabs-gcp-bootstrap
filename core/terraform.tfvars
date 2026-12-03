project_id            = "alpha-dev-514516"
region                = "europe-west2"
state_bucket_name     = "alpha-dev-514516-tfstate-euw2"
state_bucket_location = "europe-west2"

labels = {
  managed_by  = "terraform"
  environment = "dev"
  owner       = "cloudlabs"
}

required_apis = [
  "iam.googleapis.com",
  "sts.googleapis.com",
  "iamcredentials.googleapis.com",
  "cloudresourcemanager.googleapis.com",
  "cloudidentity.googleapis.com",
  "serviceusage.googleapis.com",
  "storage.googleapis.com",
]