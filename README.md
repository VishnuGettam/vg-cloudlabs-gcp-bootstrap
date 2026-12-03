# vg-cloudlabs-gcp-bootstrap

Foundational GCP resources are split into three independent Terraform roots and GCS states:

| Root | Resources | GCS prefix |
| --- | --- | --- |
| `core/` | Required APIs; uses the existing, externally managed state bucket | `terraform/bootstrap/core` |
| `service-accounts/` | Terraform identity and access service accounts | `terraform/bootstrap/service-accounts` |
| `workload-identity/` | GitHub WIF pool/provider and service-account impersonation bindings | `terraform/bootstrap/workload-identity` |

WIF impersonation bindings remain with the WIF provider because they depend on both the WIF pool and the service accounts. The workload-identity root reads service-account names from the `service-accounts/` remote state. Apply the roots in the order shown above.

## Prerequisites

- Terraform 1.7 or later and Google provider 6.x
- Google Cloud CLI and an operator identity authorized to enable APIs, create a bucket and service accounts, and configure WIF
- A globally unique GCS bucket name
- GitHub repositories using Actions OIDC

## Configure

Each root has a `terraform.tfvars` configured for the supplied project and region. If those files are missing, copy each root's example to its own `terraform.tfvars`:

```powershell
# Core
Copy-Item core\backend_override.tf.example core\backend_override.tf
Copy-Item .\core\terraform.tfvars.example .\core\terraform.tfvars

# service-accounts
Copy-Item .\service-accounts\terraform.tfvars.example .\service-accounts\terraform.tfvars

# workload-identity
Copy-Item .\workload-identity\terraform.tfvars.example .\workload-identity\terraform.tfvars
```

The former repository-root `terraform.tfvars` is not loaded by these roots. Split its values into the three root-specific files above. The suggested state bucket name must be globally available; verify it before applying and change it in both `core/terraform.tfvars` and `workload-identity/terraform.tfvars` if it is already taken. Keep these configuration files free of credentials. Commit the non-secret configuration so CI plans the intended configuration.

## First apply

The state bucket already exists and is managed externally. Verify it has versioning enabled, uniform bucket-level access, public access prevention, and that your Terraform operators and CI identities can read/write state objects. Authenticate Terraform with an operator identity:

```powershell

# Authentication
gcloud auth application-default login
gcloud auth application-default set-quota-project alpha-dev-514516


# Core 
 
# Phase 1: local state
Copy-Item core\backend_override.tf.example core\backend_override.tf
if (-not (Test-Path .\core\terraform.tfvars)) {
  Copy-Item .\core\terraform.tfvars.example .\core\terraform.tfvars
}

terraform -chdir=core init
terraform -chdir=core fmt
terraform -chdir=core validate
terraform -chdir=core plan -out tfplan      # expect: 8 to add, 0 change, 0 destroy
terraform -chdir=core apply tfplan

# Phase 2: migrate to the bucket
Remove-Item core\backend_override.tf
terraform -chdir=core init -backend-config=backend.hcl -migrate-state   # answer: yes
terraform -chdir=core plan                  # expect: No changes
gcloud storage ls gs://alpha-dev-514516-tfstate-euw2/terraform/bootstrap/core/
Remove-Item core\terraform.tfstate, core\terraform.tfstate.backup, core\tfplan

```

Initialize and apply the remaining roots in dependency order:

```powershell
$bucket = terraform -chdir=core output -raw state_bucket_name
terraform -chdir=service-accounts init `
  -backend-config="bucket=$bucket" `
  -backend-config="prefix=terraform/bootstrap/service-accounts"
terraform -chdir=service-accounts validate
terraform -chdir=service-accounts apply -var-file=terraform.tfvars

terraform -chdir=workload-identity init `
  -backend-config="bucket=$bucket" `
  -backend-config="prefix=terraform/bootstrap/workload-identity"
terraform -chdir=workload-identity validate
terraform -chdir=workload-identity plan -var-file=terraform.tfvars
terraform -chdir=workload-identity apply -var-file=terraform.tfvars
```

Each root has its own state object and lock. Do not initialize a root until its GCS bucket exists. If the former single-root bootstrap was already applied, stop before applying these new roots; back up and migrate the old state resource-by-resource to avoid duplicate management.

## Outputs and authentication

Read the root-specific outputs:

```powershell
terraform -chdir=core output -raw state_bucket_name
terraform -chdir=service-accounts output -raw identity_sa_email
terraform -chdir=service-accounts output -raw access_sa_email
terraform -chdir=workload-identity output -raw workload_identity_provider
```

The GitHub Actions and Cloud Build files contain the current WIF provider, service-account emails, and state-bucket name directly. These are resource identifiers, not credentials. The Actions authenticate using GitHub OIDC through `google-github-actions/auth@v2`; do not add service-account keys, access tokens, or other credentials to Git.

If these GCP identifiers change, update the workflow and Cloud Build files in all affected repositories.

The service accounts are created without broad GCP roles. Grant only the permissions each root needs through a separately reviewed IAM policy. In particular, grant the identity service account the permissions needed to manage these bootstrap resources before enabling GitHub Actions applies.

## CI and Cloud Build

The GitHub workflows initialize, validate, and plan all three roots in order on pull requests, then apply them in order after merges to `main`. Cloud Build runs init, validate, plan, and apply for each root in the same order. Require manual approval on production Cloud Build triggers.
