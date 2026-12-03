# Service-accounts stack – Runbook

Operator runbook for the `service-accounts/` root of `vg-cloudlabs-gcp-bootstrap`.
Run from the **repository root** in PowerShell, as the operator `admin@vg-cloudlabs.in`.

| Item | Value |
| --- | --- |
| Project | `alpha-dev-514516` |
| Folder | `Sandbox-OU` (`folders/825808304433`) |
| State bucket | `alpha-dev-514516-tfstate-euw2` (created by `core/`) |
| State prefix | `terraform/bootstrap/service-accounts` |
| Creates | 3 pipeline service accounts (one per repo) + their role grants |
| Depends on | `core/` applied (APIs enabled, bucket exists) |
| Run by | Operator laptop first; GitHub Actions as `svc-tf-bootstrap` (OIDC verified by the smoke test on 2026-12-03) |

> Run the steps **one at a time** and review every `plan` before applying.
> **No org-level grants:** everything is scoped to the project or the `Sandbox-OU` folder.

---

## Service accounts

Each GitHub repo gets its own service account – its identity when the pipeline logs in to GCP through OIDC.
The three bootstrap stacks (`core`, `service-accounts`, `workload-identity`) all share the bootstrap SA.

| Key | account_id | Used by repo |
| --- | --- | --- |
| `bootstrap` | `svc-tf-bootstrap` | `vg-cloudlabs-gcp-bootstrap` |
| `identity` | `svc-iam-grp-creator` | `vg-cloudlabs-gcp-identity` |
| `access` | `svc-iam-acl-grantor` | `vg-cloudlabs-gcp-access` |

All three are defined in `terraform.tfvars` under `service_accounts` and created by one `for_each` resource protected by `prevent_destroy`.

## Roles

Defined in `terraform.tfvars` under `sa_roles`; `iam.tf` loops over them.

| SA | Project roles (`alpha-dev-514516`) | Folder roles (`Sandbox-OU`) | Why |
| --- | --- | --- | --- |
| `svc-tf-bootstrap` | Service Account Admin, Project IAM Admin, Service Usage Admin, Workload Identity Pool Admin, Storage Admin | Folder IAM Admin | Manages APIs, SAs, WIF and the state bucket; grants folder roles to the access SA |
| `svc-iam-grp-creator` | Service Usage Consumer | – | Manages Google Groups (Groups Admin is a manual step, below) |
| `svc-iam-acl-grantor` | – | Folder IAM Admin, Project IAM Admin | Grants group roles on the folder and every project inside it |
| All three | `roles/storage.objectAdmin` on the state bucket, **limited to their own prefix** | | Each repo can only read/write its own state |

| SA | State prefix |
| --- | --- |
| bootstrap | `terraform/bootstrap/` (covers all three bootstrap stacks) |
| identity | `terraform/identity/` |
| access | `terraform/access/` |

Folder roles are inherited by every project in `Sandbox-OU`, including future ones, but by nothing outside it.

## Files

| File | What it holds |
| --- | --- |
| `versions.tf` | Terraform `~> 1.16`, Google provider `~> 8.0` |
| `providers.tf` | Provider with project, region and `default_labels` |
| `backend.tf` | Empty `gcs` backend |
| `backend.hcl` | Bucket and prefix for this root |
| `variables.tf` | Phase 1: `project_id`, `region`, `labels`, `service_accounts`. Phase 2: `folder_id`, `sa_roles`, `state_bucket_name`. No defaults |
| `terraform.tfvars` | All values for this environment |
| `service_accounts.tf` | `google_service_account.pipeline` (`for_each`, `prevent_destroy`) |
| `iam.tf` | Project, folder and prefix-scoped bucket grants. The bucket condition `expression` is kept on **one line** (see Troubleshooting) |
| `outputs.tf` | `service_accounts` map: `email` and `name` per key |

---

## 1. Authentication

```powershell
gcloud auth application-default login
gcloud auth application-default set-quota-project alpha-dev-514516
```

Sign in as `admin@vg-cloudlabs.in`. Re-run `set-quota-project` after every new login.

## 2. Find the folder ID (once)

```powershell
gcloud resource-manager folders list --organization=889349489199 --format="table(displayName,name)"
```

Copy the `name` of `Sandbox-OU` (e.g. `folders/123456789012`) into `folder_id` in `terraform.tfvars`.
Confirm the project sits in that folder:

```powershell
gcloud projects describe alpha-dev-514516 --format="value(parent.type,parent.id)"
```

---

## 3. Phase 1 – Create the service accounts

The bucket already exists, so this root starts on the GCS backend directly. No override file and no state migration.

```powershell
terraform -chdir=service-accounts init "-backend-config=backend.hcl"
terraform -chdir=service-accounts fmt
terraform -chdir=service-accounts validate
terraform -chdir=service-accounts plan -out tfplan
```

**Checkpoint:** `Plan: 3 to add, 0 to change, 0 to destroy`. Anything else – stop and fix the code.

```powershell
terraform -chdir=service-accounts apply tfplan
Remove-Item service-accounts\tfplan -ErrorAction SilentlyContinue
```

> Quote every `-backend-config` and `-var-file` argument: PowerShell splits unquoted arguments that contain a dot.

## 4. Phase 2 – Grant the roles

`init` is not needed again. The plan must add only role grants; the service accounts must show **no changes**.

```powershell
terraform -chdir=service-accounts fmt
terraform -chdir=service-accounts validate
terraform -chdir=service-accounts plan -out tfplan
```

**Checkpoint:** `Plan: 12 to add, 0 to change, 0 to destroy`

| Resource | Count |
| --- | --- |
| `google_project_iam_member.pipeline` | 6 (5 bootstrap + 1 identity) |
| `google_folder_iam_member.pipeline` | 3 (1 bootstrap + 2 access) |
| `google_storage_bucket_iam_member.state_prefix` | 3 (one per SA) |
| `google_organization_iam_member` | **0** – must not appear |

```powershell
terraform -chdir=service-accounts apply tfplan
Remove-Item service-accounts\tfplan -ErrorAction SilentlyContinue
```

## 5. Manual step – Groups Admin for the identity SA

GCP IAM cannot grant this Workspace/Cloud Identity admin role, so it is done once in the Admin console:

1. Sign in to **admin.google.com** as `admin@vg-cloudlabs.in` (super admin).
2. Go to **Account → Admin roles → Groups Admin → Admins**.
3. Click **Assign service accounts**, add `svc-iam-grp-creator@alpha-dev-514516.iam.gserviceaccount.com`, then **Assign role**.
4. Check it is listed with Type `Service account`, scope `All organizational units`, expiration `Never`.

The change can take a few minutes (occasionally up to an hour) to take effect.

**Record:** Groups Admin assigned to `svc-iam-grp-creator` on 2026-12-03 – scope: all OUs, no expiry.

---

## 6. Verify

```powershell
# Service accounts
terraform -chdir=service-accounts output service_accounts
gcloud iam service-accounts list --project=alpha-dev-514516 --format="table(email,displayName)"

# Project roles
gcloud projects get-iam-policy alpha-dev-514516 `
  --flatten="bindings[].members" `
  --filter="bindings.members:svc-" `
  --format="table(bindings.role,bindings.members)"

# Folder roles (Sandbox-OU)
gcloud resource-manager folders get-iam-policy 825808304433 `
  --flatten="bindings[].members" `
  --filter="bindings.members:svc-" `
  --format="table(bindings.role,bindings.members)"

# Bucket grants (with conditions)
gcloud storage buckets get-iam-policy gs://alpha-dev-514516-tfstate-euw2 --format=json

# State file
gcloud storage ls gs://alpha-dev-514516-tfstate-euw2/terraform/bootstrap/service-accounts/
```

| Check | Expected |
| --- | --- |
| `output` | `bootstrap`, `identity`, `access`, each with `email` and `name` |
| `service-accounts list` | All three SAs listed |
| Project policy | 6 grants across bootstrap and identity |
| Folder policy | 3 grants: bootstrap ×1, access ×2 |
| Bucket policy | 3 `objectAdmin` grants, each with a `state-prefix-<key>` condition |
| `storage ls` | `default.tfstate` |

---

## 7. Day-2 changes

After GitHub Actions is set up, **all changes go through a pull request**.

| Change | Where | Expected plan |
| --- | --- | --- |
| Add a service account for a new repo | new entry in `service_accounts` **and** `sa_roles` | SA + its grants `to add` |
| Add or remove a role | that SA's list in `sa_roles` | `1 to add` / `1 to destroy` |
| Change display name or description | `service_accounts` entry | in-place update |
| Rename a key or change `account_id` | **avoid** | replacement, blocked by `prevent_destroy` |

The map keys (`bootstrap`, `identity`, `access`) and `account_id` values are permanent.
Removing a role from `sa_roles` revokes only that grant; `_iam_member` resources never touch grants made by others.

## 8. New environment (QA)

1. Apply `core/` for the QA project first.
2. Set the QA `project_id`, `region`, `labels`, `service_accounts`, `folder_id`, `state_bucket_name` and `sa_roles` in this root's tfvars.
3. Create a QA `backend.hcl` with the QA bucket name.
4. Run sections 1 to 6.

## 9. Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `No positional arguments are expected` | Unquoted argument with a dot – wrap it in quotes |
| `No value for required variable` | A variable is missing from `terraform.tfvars` (no defaults by design) |
| Editor: `An attribute named "x" is not expected here` | The variable is not declared in this root's `variables.tf` |
| `folder_id must look like folders/<number>` | Placeholder still in tfvars – run section 2 |
| `account_id` validation error | 6–30 chars, lowercase, digits and hyphens, starting with a letter |
| `Every sa_roles key must match a key in service_accounts` | Typo in an `sa_roles` key |
| `409` service account already exists | The ID was used or deleted recently – choose a new `account_id` |
| Plan wants to destroy an SA | A key or `account_id` changed – revert it |
| `403` on apply | Re-run authentication and `set-quota-project`; operator needs folder IAM rights on `Sandbox-OU` |
| Pipeline later gets `403` on state | SA's `state_prefix` doesn't match the repo's backend prefix |
| Plan wants to **replace** `state_prefix` bindings and the only diff in `condition.expression` is a line break | CRLF vs LF: a multi-line heredoc applied from Windows differs from the same file checked out on Linux CI. Keep IAM condition expressions on **one line** (or wrap with `replace(..., "\r", "")`). Fixed on 2026-12-03 by replacing the 3 bindings once from the operator laptop |
| `bucket = "b/<name>" -> "<name>"` in a plan | Provider ID format only; disappears once the binding is (re)created |

## Do not

- Grant org-level roles – scope everything to the project or `Sandbox-OU`.
- Create service-account keys – pipelines log in only through OIDC.
- Commit or share `*.tfstate*`, `tfplan` or `.terraform/`.
- Edit service accounts or their roles in the console – change tfvars instead.
- Use `_iam_binding` or `_iam_policy` resources – they can remove other people's access.
- Use multi-line heredocs for values sent to GCP verbatim (IAM condition expressions) – line endings differ between Windows and CI.

## Next

`workload-identity/` root is applied and the OIDC smoke test passes for all three roots.
Next: the plan/apply pipeline – plan on pull requests, apply on `main` behind the `bootstrap-apply` environment.
