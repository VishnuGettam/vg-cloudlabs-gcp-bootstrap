# GCP bootstrap (Terraform + GitHub OIDC)

Foundation layer for a GCP landing zone. This repository creates everything the other infrastructure
repositories need before they can run their own pipelines:

- the core APIs and the **Terraform state bucket**
- one **pipeline service account per repository**, with least-privilege roles
- **Workload Identity Federation (WIF)** so GitHub Actions can log in to GCP **without any keys**

After the first run from an operator laptop, every change goes through a **pull request**:
plan on the PR, apply after merge behind a **manual approval**.

> Values in angle brackets (`<bucket_name>`, `<gcp_projectid>`, …) are placeholders.
> Replace them with the values for your organization, see [Placeholders](#placeholders).

---

## Contents

- [Architecture](#architecture)
- [Repository layout](#repository-layout)
- [Placeholders](#placeholders)
- [Prerequisites](#prerequisites)
- [First-time setup (operator laptop)](#first-time-setup-operator-laptop)
  - [1. Operator authentication](#1-operator-authentication)
  - [2. core/: APIs and state bucket](#2-core-apis-and-state-bucket)
  - [3. service-accounts/: pipeline identities and roles](#3-service-accounts-pipeline-identities-and-roles)
  - [4. workload-identity/: GitHub OIDC trust](#4-workload-identity-github-oidc-trust)
  - [5. GitHub configuration](#5-github-configuration)
  - [6. OIDC smoke test](#6-oidc-smoke-test)
  - [7. Protect main and enable the pipeline](#7-protect-main-and-enable-the-pipeline)
- [Day-2 changes (pull request flow)](#day-2-changes-pull-request-flow)
- [CI/CD workflows](#cicd-workflows)
- [Conventions and rules](#conventions-and-rules)
- [Troubleshooting](#troubleshooting)
- [New environment or new organization](#new-environment-or-new-organization)

---

## Architecture

### Three repositories

| Repository | Purpose | Pipeline service account |
| --- | --- | --- |
| `<bootstrap_repo>` (this repo) | APIs, state bucket, pipeline SAs and roles, WIF pool/provider/bindings | `<bootstrap_sa_id>` |
| `<identity_repo>` | Google Groups and memberships (**who**) | `<identity_sa_id>` |
| `<access_repo>` | Group → role bindings on folders and projects (**what they can do**) | `<access_sa_id>` |

### Three Terraform roots in this repository

Each root has its own state, so a change in one root cannot touch another.

| Order | Root | Creates | State prefix |
| --- | --- | --- | --- |
| 1 | `core/` | Required APIs + the state bucket | `terraform/bootstrap/core` |
| 2 | `service-accounts/` | Pipeline SAs, project/folder roles, prefix-scoped state access | `terraform/bootstrap/service-accounts` |
| 3 | `workload-identity/` | WIF pool, GitHub OIDC provider, repo → SA impersonation bindings | `terraform/bootstrap/workload-identity` |

`workload-identity/` reads the service-account names from the `service-accounts/` state through
`terraform_remote_state`. Always apply in the order above.

### How a pipeline logs in

```text
GitHub Actions job --(signed OIDC token)--> Google STS
                    checks it against the WIF provider:
                      issuer    = https://token.actions.githubusercontent.com
                      condition = assertion.repository_owner == "<github_owner>"
                  <--(short-lived federated token)--
GitHub Actions job --(impersonate)--> the repo's own SA (needs roles/iam.workloadIdentityUser)
                  <--(short-lived access token)--
GitHub Actions job --> GCP APIs with that SA's roles. No keys stored anywhere.
```

### Scope of permissions

All pipeline grants are on the **project** `<gcp_projectid>` or the **folder** `<folder_id>`.
There are **no organization-level grants**. Folder grants are inherited by every project in the folder and
by nothing outside it.

---

## Repository layout

```text
<bootstrap_repo>/
├── .github/
│   ├── workflows/
│   │   ├── oidc-smoke-test.yml      read-only health check (manual)
│   │   └── terraform.yml            plan on every PR, apply on main with approval
│   └── dependabot.yml               optional: keeps action versions current
├── core/
│   ├── versions.tf  providers.tf  backend.tf  backend.hcl  backend_override.tf.example
│   ├── variables.tf  apis.tf  storage.tf  outputs.tf
│   └── terraform.tfvars  terraform.tfvars.example  core-RUNBOOK.md
├── service-accounts/
│   ├── versions.tf  providers.tf  backend.tf  backend.hcl
│   ├── variables.tf  service_accounts.tf  iam.tf  outputs.tf
│   └── terraform.tfvars  terraform.tfvars.example  service-accounts-RUNBOOK.md
├── workload-identity/
│   ├── versions.tf  providers.tf  backend.tf  backend.hcl
│   ├── variables.tf  locals.tf  workload_identity.tf  iam.tf  outputs.tf
│   └── terraform.tfvars  terraform.tfvars.example  workload-identity-RUNBOOK.md
├── .gitignore  .gitattributes  CODEOWNERS
└── README.md
```

Each root has a **runbook** with the detailed commands, checkpoints and troubleshooting for that root.

---

## Placeholders

| Placeholder | Meaning | Example format |
| --- | --- | --- |
| `<domain>` | Cloud Identity / Workspace domain | `example.com` |
| `<operator_email>` | Super admin / operator account | `admin@<domain>` |
| `<org_id>` | Organization ID | `123456789012` |
| `<folder_id>` | Folder that scopes all non-project grants | `folders/123456789012` |
| `<folder_number>` | The number part of `<folder_id>` | `123456789012` |
| `<gcp_projectid>` | Project hosting the bootstrap resources | `myproj-dev-123456` |
| `<gcp_project_number>` | Numeric project number (used in the WIF provider name) | `123456789012` |
| `<region>` | Default region / state bucket location | `europe-west2` |
| `<bucket_name>` | Terraform state bucket: `<gcp_projectid>-tfstate-<region_code>` | `myproj-dev-123456-tfstate-euw2` |
| `<github_owner>` | GitHub user or organization | `my-github-user` |
| `<bootstrap_repo>` / `<identity_repo>` / `<access_repo>` | Repository names | `org-gcp-bootstrap` |
| `<bootstrap_sa_id>` / `<identity_sa_id>` / `<access_sa_id>` | Service-account IDs (6 to 30 chars) | `svc-tf-bootstrap` |
| `<pool_id>` / `<provider_id>` | WIF pool and provider IDs | `iac-github-pool` / `github-provider` |
| `<wif_provider>` | Full provider name | `projects/<gcp_project_number>/locations/global/workloadIdentityPools/<pool_id>/providers/<provider_id>` |
| `<approval_env>` | GitHub environment that gates apply | `bootstrap-apply` |
| `<tf_version>` | Terraform version pinned in CI | `1.16.1` |

Service-account emails follow the pattern `<sa_id>@<gcp_projectid>.iam.gserviceaccount.com`.

---

## Prerequisites

| Requirement | Check |
| --- | --- |
| GCP organization (Cloud Identity Free is enough), folder `<folder_id>`, project `<gcp_projectid>` inside it, billing linked | `gcloud organizations list`, `gcloud projects describe <gcp_projectid>` |
| Operator account with org/folder/project admin rights | `gcloud auth list` |
| Terraform matching `required_version` (`~> 1.16`) | `terraform version` |
| Google provider `~> 8.0` | pinned in `versions.tf` / `.terraform.lock.hcl` |
| Google Cloud CLI | `gcloud version` |
| GitHub CLI logged in to `<github_owner>` | `gh auth status` |
| APIs `serviceusage` and `cloudresourcemanager` enabled manually once | `gcloud services enable serviceusage.googleapis.com cloudresourcemanager.googleapis.com --project=<gcp_projectid>` |

> **Windows:** if Smart App Control or WDAC blocks the provider binary
> (`An Application Control policy has blocked this file`), run Terraform from **WSL2** or **Cloud Shell**.

---

## First-time setup (operator laptop)

Run every command from the **repository root**. Terraform uses `-chdir=<root>`, so you never `cd` into a folder.
Stop at every checkpoint and do not continue until it passes.

> **PowerShell:** quote any flag that contains a dot, e.g. `"-backend-config=backend.hcl"`.
> Otherwise Terraform fails with *No positional arguments are expected*.

### 1. Operator authentication

Terraform uses **Application Default Credentials**, which are separate from the `gcloud auth login` session.
Both must be the operator account.

```powershell
gcloud auth login <operator_email>
gcloud config set project <gcp_projectid>
gcloud auth application-default login
gcloud auth application-default set-quota-project <gcp_projectid>   # re-run after every ADC login
```

**Checkpoint**

```powershell
gcloud config list                                  # account = <operator_email>
gcloud auth application-default print-access-token  # returns a token
gcloud organizations list                           # shows <org_id>
```

### 2. core/: APIs and state bucket

The state bucket does not exist yet, so the first apply uses **local state**, which is then **migrated** into the bucket.

Fill in `core/terraform.tfvars`: `project_id`, `region`, `state_bucket_name`, `labels`, `required_apis`.
Set `core/backend.hcl` to `bucket = "<bucket_name>"`, `prefix = "terraform/bootstrap/core"`.

```powershell
gcloud storage buckets describe gs://<bucket_name>          # must FAIL (404): the name is still free

# Phase 1: local state
Copy-Item core\backend_override.tf.example core\backend_override.tf
if (-not (Test-Path .\core\terraform.tfvars)) { Copy-Item .\core\terraform.tfvars.example .\core\terraform.tfvars }

terraform -chdir=core init
terraform -chdir=core fmt -recursive
terraform -chdir=core validate
terraform -chdir=core plan -out tfplan
```

**Checkpoint:** `Plan: <api_count + 1> to add, 0 to change, 0 to destroy` (one `google_project_service` per API + the bucket).

```powershell
terraform -chdir=core apply tfplan

# Phase 2: migrate the state into the bucket
Remove-Item core\backend_override.tf
terraform -chdir=core init "-backend-config=backend.hcl" -migrate-state   # answer: yes
terraform -chdir=core plan                                                   # must say: No changes
gcloud storage ls gs://<bucket_name>/terraform/bootstrap/core/               # lists default.tfstate
Remove-Item core\terraform.tfstate, core\terraform.tfstate.backup, core\tfplan -ErrorAction SilentlyContinue
```

> Delete the local state files **only** after both checks pass. Until then they are the only copy.

**Checkpoint (bucket)**

```powershell
gcloud storage buckets describe gs://<bucket_name> `
  --format="yaml(location,public_access_prevention,uniform_bucket_level_access,versioning_enabled,soft_delete_policy,lifecycle_config,labels)"
```

| Field | Expected |
| --- | --- |
| `public_access_prevention` | `enforced` |
| `uniform_bucket_level_access` / `versioning_enabled` | `true` / `true` |
| `soft_delete_policy` | 7 days |
| `lifecycle_config` | keep 10 noncurrent versions; delete noncurrent versions after 90 days |
| `retention_policy`, event holds | absent |

### 3. service-accounts/: pipeline identities and roles

One service account **per repository**. The three bootstrap roots share `<bootstrap_sa_id>`.
Accounts are created first (apply 1), then roles are added (apply 2).

Fill in `service-accounts/terraform.tfvars`: `project_id`, `region`, `labels`, `service_accounts`, `folder_id`,
`state_bucket_name`, `sa_roles`. Set `backend.hcl` to `prefix = "terraform/bootstrap/service-accounts"`.
The bucket already exists, so this root starts on the GCS backend directly.

```powershell
terraform -chdir=service-accounts init "-backend-config=backend.hcl"
terraform -chdir=service-accounts fmt -recursive
terraform -chdir=service-accounts validate
terraform -chdir=service-accounts plan -out tfplan
terraform -chdir=service-accounts apply tfplan
```

**Checkpoints**

| Apply | Expected plan |
| --- | --- |
| 1: service accounts only | `3 to add` (one per repository) |
| 2: with `iam.tf` and `sa_roles` | only role grants added; the service accounts show **no changes**; **no** `google_organization_iam_member` |

Reference role design:

| SA | Project roles (`<gcp_projectid>`) | Folder roles (`<folder_id>`) | State prefix |
| --- | --- | --- | --- |
| `<bootstrap_sa_id>` | Service Account Admin, Project IAM Admin, Service Usage Admin, Workload Identity Pool Admin, Storage Admin | Folder IAM Admin | `terraform/bootstrap/` |
| `<identity_sa_id>` | Service Usage Consumer | none | `terraform/identity/` |
| `<access_sa_id>` | none | Folder IAM Admin, Project IAM Admin | `terraform/access/` |

Every SA also gets `roles/storage.objectAdmin` on `<bucket_name>`, **limited by an IAM condition to its own state prefix**.

```powershell
terraform -chdir=service-accounts output service_accounts
gcloud iam service-accounts list --project=<gcp_projectid> --format="table(email,displayName)"
gcloud projects get-iam-policy <gcp_projectid> --flatten="bindings[].members" `
  --filter="bindings.members:svc-" --format="table(bindings.role,bindings.members)"
gcloud resource-manager folders get-iam-policy <folder_number> --flatten="bindings[].members" `
  --filter="bindings.members:svc-" --format="table(bindings.role,bindings.members)"
```

**Manual step: Groups Admin for the identity SA.** This is a Cloud Identity admin role, not a GCP IAM role,
so Terraform cannot grant it.

1. In admin.google.com, signed in as the super admin, go to **Account → Admin roles → Groups Admin → Admins**.
2. Click **Assign service accounts**, add `<identity_sa_id>@<gcp_projectid>.iam.gserviceaccount.com`, then click **Assign role**.
3. Check: Type *Service account*, scope *All organizational units*, expiration *Never*. Record the date in the runbook.

### 4. workload-identity/: GitHub OIDC trust

Fill in `workload-identity/terraform.tfvars`: `project_id`, `state_bucket_name`, `github_owner`, `labels`,
`github_repositories` (keys must match the `service_accounts` keys). Set `backend.hcl` to `prefix = "terraform/bootstrap/workload-identity"`.

```powershell
terraform -chdir=workload-identity init "-backend-config=backend.hcl"
terraform -chdir=workload-identity fmt -recursive
terraform -chdir=workload-identity validate
terraform -chdir=workload-identity plan -out tfplan
terraform -chdir=workload-identity apply tfplan
terraform -chdir=workload-identity output github_actions_config
```

**Checkpoint:** `Plan: <2 + number of repos> to add` (pool, provider, one `wif_user` binding per repository).
Each binding key must pair the matching SA and repo, e.g. `bootstrap|<github_owner>/<bootstrap_repo>`.

```powershell
foreach ($sa in "<bootstrap_sa_id>","<identity_sa_id>","<access_sa_id>") {
  gcloud iam service-accounts get-iam-policy "$sa@<gcp_projectid>.iam.gserviceaccount.com" `
    --format="table(bindings.role,bindings.members)"
}
```

Each SA must have exactly one `roles/iam.workloadIdentityUser` member,
`principalSet://…/attribute.repository/<github_owner>/<its-own-repo>`.

### 5. GitHub configuration

These values are identifiers, not credentials, so store them as **Variables**, not Secrets.

```powershell
$wif = "<wif_provider>"
gh variable set GCP_WIF_PROVIDER --repo <github_owner>/<bootstrap_repo> --body $wif
gh variable set GCP_SA_EMAIL     --repo <github_owner>/<bootstrap_repo> --body "<bootstrap_sa_id>@<gcp_projectid>.iam.gserviceaccount.com"
gh variable list --repo <github_owner>/<bootstrap_repo>
```

Repeat for `<identity_repo>` and `<access_repo>` with their own SA emails once those repositories exist.

Minimum settings for any workflow that logs in to GCP:

```yaml
permissions:
  contents: read
  id-token: write   # required: without it GitHub issues no OIDC token
steps:
  - uses: actions/checkout@v5
  - uses: google-github-actions/auth@v3
    with:
      workload_identity_provider: ${{ vars.GCP_WIF_PROVIDER }}
      service_account: ${{ vars.GCP_SA_EMAIL }}
```

### 6. OIDC smoke test

`oidc-smoke-test.yml` is **read-only**. It verifies the pipeline identity, lists the state prefix and plans all
three roots. It fails if any plan shows changes. A `workflow_dispatch` workflow can only be triggered once the file
is on the default branch.

Before the first run, commit `terraform.tfvars`, `backend.hcl` and `.terraform.lock.hcl` for all roots, and run
`terraform fmt -recursive` locally.

```powershell
gh workflow run oidc-smoke-test.yml --repo <github_owner>/<bootstrap_repo>
Start-Sleep -Seconds 10
$run = gh run list --workflow=oidc-smoke-test.yml --repo <github_owner>/<bootstrap_repo> --limit 1 --json databaseId --jq ".[0].databaseId"
gh run watch $run --repo <github_owner>/<bootstrap_repo> --exit-status
gh run view  $run --repo <github_owner>/<bootstrap_repo> --log-failed     # only if something failed
```

**Checkpoint:** all 4 jobs pass. The token identity is `<bootstrap_sa_id>@…`, and every root reports **no changes**.

> In CI, `gcloud auth list` shows *No credentialed accounts*. That is expected with `auth@v3`.
> Verify the identity with `gcloud auth print-access-token` and the `oauth2.googleapis.com/tokeninfo` endpoint.

### 7. Protect main and enable the pipeline

**Branch ruleset:** go to **Settings → Rules → Rulesets → New branch ruleset**.

| Setting | Value |
| --- | --- |
| Name / enforcement | `protect-main` / Active |
| Target | Default branch |
| Rules | Restrict deletions, block force pushes, require a pull request (0 approvals for a single maintainer) |
| Status checks | Added after the first pipeline run: `Plan core`, `Plan service-accounts`, `Plan workload-identity` |

**Approval environment:** go to **Settings → Environments → New environment** `<approval_env>`.

| Setting | Value |
| --- | --- |
| Required reviewers | Maintainer(s) |
| Allow administrators to bypass | **Off** |
| Deployment branches | `main` only |

> On GitHub Free, rulesets and required reviewers are only enforced on **public** repositories.
> Private repositories need GitHub Pro or Team.

**Checkpoint:** a direct `git push` to `main` is rejected; the environment shows 2 protection rules.

Add `.github/workflows/terraform.yml` through a pull request, merge it, approve the apply, then add the three
`Plan …` jobs as required status checks.

---

## Day-2 changes (pull request flow)

```powershell
git checkout main ; git pull
git checkout -b feat/<short-name>
# edit tfvars / code, then:
git add -A ; git commit -m "<message>"
git push -u origin feat/<short-name>
gh pr create --fill --repo <github_owner>/<bootstrap_repo>
gh pr view feat/<short-name> --comments --repo <github_owner>/<bootstrap_repo>   # read the plan comments
gh pr merge feat/<short-name> --squash --delete-branch --repo <github_owner>/<bootstrap_repo>
# Actions → Terraform bootstrap → run on main → Review deployments → Approve and deploy
```

| Change | Where | Expected plan |
| --- | --- | --- |
| Enable an API | `core` → `required_apis` | 1 to add |
| Stop managing an API | `core` → `required_apis` | 1 to destroy (the API stays enabled: `disable_on_destroy = false`) |
| Change common labels | `labels` in each root | in-place updates |
| Add or remove a role | `service-accounts` → `sa_roles` | 1 to add / 1 to destroy (that grant only) |
| New pipeline repository | 1) `service-accounts`: `service_accounts` + `sa_roles`; 2) `workload-identity`: `github_repositories` | SA + grants; then 1 binding |
| Allow another repo to use an SA | `workload-identity` → `github_repositories` | 1 to add |
| Health / drift check | run the smoke test | all jobs pass, no changes |

> **Self-lockout:** a PR that removes roles from `<bootstrap_sa_id>` can lock the pipeline out of this repository.
> Review such plans carefully. To recover, run the affected root from the operator laptop. Never create SA keys.

---

## CI/CD workflows

| Workflow | Trigger | What it does |
| --- | --- | --- |
| `terraform.yml` | **Every** pull request to `main` | Runs fmt-check, validate and plan for core → service-accounts → workload-identity. Posts the plan as a PR comment and job summary. Never applies |
| `terraform.yml` | Push to `main` touching Terraform code or the workflow (not `*.md`) | Re-plans and saves the plan files. One **Apply** job waits for approval in `<approval_env>`, then applies the saved plans in order. Roots without changes are skipped |
| `terraform.yml` | `workflow_dispatch` | Manual run of the same flow |
| `oidc-smoke-test.yml` | `workflow_dispatch` | Read-only identity and drift check |

- **Saved plans:** the apply runs exactly what was reviewed. If the state changed in the meantime, Terraform refuses (*saved plan is stale*).
- **Concurrency:** both workflows share one concurrency group, so two Terraform runs never overlap.
- **Path filters:** keep them **only** on `push`. With required status checks, a path filter on `pull_request` leaves docs-only PRs waiting forever.
- **CI Terraform version:** CI pins `<tf_version>`, which must satisfy `required_version` in every root.

---

## Conventions and rules

- **Everything in tfvars:** variables have **no defaults**; every value lives in `terraform.tfvars`. Keep `terraform.tfvars.example` complete.
- **Data-driven:** APIs, service accounts, roles and repo bindings are maps/sets in tfvars, looped with `for_each`.
- **Additive IAM only:** use `*_iam_member` resources. Never `*_iam_binding` or `*_iam_policy`, which can remove access granted by others.
- **`prevent_destroy`:** set on the state bucket, the service accounts, the WIF pool and the provider. Map keys and `account_id` values are permanent.
- **One-line IAM conditions:** keep condition expressions on one line. A multi-line heredoc differs between Windows (CRLF) and Linux CI (LF), and forces replacement.
- **Labels:** common labels via provider `default_labels`; resource-specific labels (e.g. `purpose`) on the resource.
- **Bucket naming:** state bucket `<gcp_projectid>-tfstate-<region_code>`, validated in `core/variables.tf`.
- **What to commit:** `*.tf`, `terraform.tfvars`, `*.example`, `backend.hcl`, `.terraform.lock.hcl`, runbooks, workflows.
- **Never commit:** `.terraform/`, `*.tfstate*`, `tfplan`, `*_override.tf`, service-account keys.
- **Never do:**
  - create service-account keys
  - grant org-level roles
  - edit bootstrap resources in the console
  - run a second CI system against the same state
  - loosen the WIF attribute condition

---

## Troubleshooting

| Symptom | Fix |
| --- | --- |
| `No positional arguments are expected` | Quote flags containing a dot in PowerShell: `"-backend-config=backend.hcl"` |
| `An Application Control policy has blocked this file` | Run Terraform from WSL2 or Cloud Shell |
| `Invalid for_each argument … list of string` | Use `set(string)` or a map |
| `No value for required variable` | Add the value to `terraform.tfvars` (no defaults by design) |
| Validation error appears only at `plan` | `validate` does not load tfvars; test with `plan` |
| Plan replaces bucket IAM bindings; only a line break differs | CRLF vs LF; put the condition expression on one line |
| `Unsupported attribute` on remote state | The `service-accounts` output changed; read the `service_accounts` map |
| `$'\r': command not found` (bash) | `sed -i 's/\r$//' <file>.sh`; enforce LF in `.gitattributes` |
| CI: `fmt -check` fails | `terraform fmt -recursive` locally, then commit |
| CI: `Unable to get ACTIONS_ID_TOKEN_REQUEST_URL` | Add `permissions: id-token: write` |
| CI: `rejected by the attribute condition` | Repo owner does not match `github_owner` |
| CI: `iam.serviceAccounts.getAccessToken denied` | No `wif_user` binding for that exact repo name |
| CI: `403` right after an IAM change | Wait about 5 minutes for propagation, then retry |
| CI: `403` on state | The SA's `state_prefix` does not match the backend prefix |
| `Unsupported Terraform Core version` | Use the same `required_version` in every root and a matching CI version |
| PR stuck *Expected – waiting for status* | Remove `paths:` from the `pull_request` trigger |
| `workflow_dispatch` cannot be triggered | Merge the workflow file to the default branch first |
| PR *Comments* tab looks empty | `gh pr view <branch> --comments --repo <github_owner>/<bootstrap_repo>` |
| `gh run watch`: no in progress runs | Wait a few seconds, or watch by run ID |
| `git add --renormalize`: unable to stat | Run `git add -A` first, then renormalize |
| Many APIs enabled that Terraform did not enable | Google's defaults for new projects; expected |

The detailed troubleshooting for each root is in its runbook.

---

## New environment or new organization

1. **Organization:** Cloud Identity on `<domain>` (DNS TXT verification) → org-level admin roles for `<operator_email>` → folder `<folder_id>` → project `<gcp_projectid>` → billing and budget alert.
2. **Placeholders:** replace every placeholder in the tfvars, `backend.hcl`, the bucket-name validation regex in `core/variables.tf`, the bucket path in `oidc-smoke-test.yml` and the workflow `TF_VERSION`.
3. **First-time setup:** run [steps 1 to 7](#first-time-setup-operator-laptop) in order.
4. **WIF provider name:** use the **new project number** in `<wif_provider>`, and update the GitHub variables (or a per-environment GitHub environment).
5. **Pool and provider IDs:** a deleted pool/provider ID stays reserved for 30 days; use a new ID if you recreate one in the same project.
