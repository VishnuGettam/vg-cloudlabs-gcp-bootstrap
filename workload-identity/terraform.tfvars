project_id        = "alpha-dev-514516"
state_bucket_name = "alpha-dev-514516-tfstate-euw2"
github_owner      = "VishnuGettam"


labels = {
  managed_by  = "terraform"
  environment = "dev"
  owner       = "cloudlabs"
}



github_repositories = {
  bootstrap = ["VishnuGettam/vg-cloudlabs-gcp-bootstrap"]
  identity  = ["VishnuGettam/vg-cloudlabs-gcp-identity"]
  access    = ["VishnuGettam/vg-cloudlabs-gcp-access"]
}


