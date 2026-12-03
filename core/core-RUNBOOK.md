# Core stack – Runbook

Operator runbook for the **`core/`** root of `vg-cloudlabs-gcp-bootstrap`.
Run from the **repository root** in PowerShell, as the operator `admin@vg-cloudlabs.in`.

| Item | Value |
|---|---|
| Project | `alpha-dev-514516` |
| State bucket | `alpha-dev-514516-tfstate-euw2` (`EUROPE-WEST2`) |
| State prefix | `terraform/bootstrap/core` |
| Creates | 7 APIs + 1 state bucket |
| Run by | Operator laptop (first run). Afterwards GitHub Actions as `svc-tf-bootstrap` (OIDC verified by the smoke test on 2026-12-03) |

> Run the steps **one at a time**. Stop and review after every `plan`.

---

## 0. Prerequisites

- Terraform `~> 1.16` → `terraform version`
- Google Cloud CLI → `gcloud version`
- Operator account with org/project admin rights
- `serviceusage` and `cloudresourcemanager` APIs already enabled on the project

## 1. Authentication

```powershell
gcloud auth application-default login
gcloud auth application-default set-quota-project alpha-dev-514516
```

Sign in as `admin@vg-cloudlabs.in` in the browser and allow all permissions.
Always re-run `set-quota-project` after a new login.

---

## 2. Phase 1 – Apply with local state

The bucket does not exist yet, so the first apply stores state locally.
`backend_override.tf` replaces the `gcs` backend with `local` without editing `backend.tf`.

```powershell
# Use local state for the first run
Copy-Item core\backend_override.tf.example core\backend_override.tf

# Create tfvars only if missing (never overwrite the real file)
if (-not (Test-Path .\core\terraform.tfvars)) {
  Copy-Item .\core\terraform.tfvars.example .\core\terraform.tfvars
}

terraform -chdir=core init
terraform -chdir=core fmt
terraform -chdir=core validate
terraform -chdir=core plan -out tfplan
```

**Checkpoint – review the plan before applying:**

| Expected | |
|---|---|
| `Plan: 8 to add, 0 to change, 0 to destroy` | 7 × `google_project_service` + 1 × `google_storage_bucket` |

If anything else appears (change/destroy, extra resources), **stop** and fix the code.

```powershell
terraform -chdir=core apply tfplan
```

---

## 3. Phase 2 – Migrate state to the bucket

```powershell
Remove-Item core\backend_override.tf
terraform -chdir=core init "-backend-config=backend.hcl" -migrate-state   # answer: yes
```

**Checkpoint – verify the migration:**

```powershell
terraform -chdir=core plan
gcloud storage ls gs://alpha-dev-514516-tfstate-euw2/terraform/bootstrap/core/
```

| Expected | |
|---|---|
| `plan` | `No changes. Your infrastructure matches the configuration.` |
| `gcloud storage ls` | lists `default.tfstate` |

**Only if both checks pass**, delete the local leftovers:

```powershell
Remove-Item core\terraform.tfstate, core\terraform.tfstate.backup, core\tfplan -ErrorAction SilentlyContinue
```

> If either check fails, **keep the local state files** – they are the only copy of the state.

---

## 4. Verify the bucket

```powershell
gcloud storage buckets describe gs://alpha-dev-514516-tfstate-euw2 `
  --format="yaml(location,public_access_prevention,uniform_bucket_level_access,versioning_enabled,soft_delete_policy,lifecycle_config,labels)"
```

| Field | Expected |
|---|---|
| `location` | `EUROPE-WEST2` |
| `public_access_prevention` | `enforced` |
| `uniform_bucket_level_access` | `true` |
| `versioning_enabled` | `true` |
| `soft_delete_policy` | `604800` seconds (7 days) |
| `lifecycle_config` | 2 rules: keep 10 noncurrent versions, delete noncurrent after 90 days |
| `labels` | `managed_by`, `environment`, `owner`, `purpose` |

**APIs managed by this root** (from `required_apis` in `terraform.tfvars`):

| API | Why |
|---|---|
| `iam.googleapis.com` | Service accounts and IAM roles |
| `sts.googleapis.com` | Exchanges GitHub OIDC tokens (WIF) |
| `iamcredentials.googleapis.com` | Service-account impersonation |
| `cloudresourcemanager.googleapis.com` | Project and folder IAM |
| `cloudidentity.googleapis.com` | Google Groups (identity repo) |
| `serviceusage.googleapis.com` | Enable and disable APIs |
| `storage.googleapis.com` | Terraform state bucket |

```powershell
gcloud services list --enabled --project=alpha-dev-514516
```

The list also shows APIs Google enables by default on every new project (BigQuery, Logging, Monitoring, Datastore, …). They are not managed by Terraform and cost nothing unless used.

---

## 5. Day-2 changes

All later changes to `core/` go through a **pull request**: the pipeline plans on the PR and applies after merge to `main`. The commands below are for break-glass runs from the operator laptop only (no override file).

| Change | Where | Expected plan |
|---|---|---|
| Enable a new API | add it to the API list in `terraform.tfvars` | `1 to add` |
| Change common labels | `labels` in `terraform.tfvars` | in-place update on the bucket |
| Remove an API from the list | `terraform.tfvars` | `1 to destroy` – API stays **enabled** in GCP (`disable_on_destroy = false`); Terraform only stops managing it |

```powershell
terraform -chdir=core init "-backend-config=backend.hcl"
terraform -chdir=core plan -out tfplan
terraform -chdir=core apply tfplan
```

---

## 6. New environment (e.g. QA)

1. Create the QA project and link billing.
2. Re-run authentication with the QA project as quota project.
3. Create QA values: `project_id`, `state_bucket_name = "<qa_project_id>-tfstate-<region>"`, labels with `environment = "qa"`.
4. Create a QA `backend.hcl` with the QA bucket name.
5. Run Phase 1 and Phase 2 above with the QA files.

---

## 7. Troubleshooting

| Symptom | Cause / fix |
|---|---|
| `init` fails: bucket does not exist | `backend_override.tf` is missing during Phase 1 – copy it again |
| `403` / `SERVICE_DISABLED` | Re-run `set-quota-project`; enable `serviceusage` / `cloudresourcemanager` manually |
| Bucket name validation error | Name must be `<project_id>-tfstate-<region>`, lowercase, ≤ 63 chars |
| `409` bucket name already exists | Bucket names are global – pick a new region suffix or name |
| Plan wants to destroy the bucket | Stop. `prevent_destroy` blocks it – check `state_bucket_location` and bucket name |
| Credentials expired | Re-run section 1 |
| `No positional arguments are expected` | PowerShell split an unquoted argument containing a dot – quote it: `"-backend-config=backend.hcl"` |
| `An Application Control policy has blocked this file` (provider `.exe`) | Windows Smart App Control / WDAC blocks the provider binary – run Terraform from WSL2 or Cloud Shell |
| `for_each` … `list of string` | `required_apis` must be `set(string)` |
| CI: `fmt -check` fails | Run `terraform fmt -recursive` locally and commit |
| Many APIs enabled that Terraform didn't enable | Google's default APIs for new projects – expected |

---

## 8. Do not

- Commit `terraform.tfstate*`, `tfplan`, `.terraform/` or `backend_override.tf`
- Create service-account keys
- Edit the bucket in the console – change the code instead
- Run `cloudbuild.yaml` – CI is GitHub Actions only

## Next

All three bootstrap roots are applied and the OIDC smoke test plans `core` with no changes.
Next: the plan/apply pipeline – plan on pull requests, apply on `main` behind the `bootstrap-apply` environment.