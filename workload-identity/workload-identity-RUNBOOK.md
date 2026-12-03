# Workload-identity stack – Runbook

Operator runbook for the `workload-identity/` root of `vg-cloudlabs-gcp-bootstrap`.
Run from the **repository root** in PowerShell, as the operator `admin@vg-cloudlabs.in`.

| Item | Value |
| --- | --- |
| Project | `alpha-dev-514516` (number `866498288421`) |
| State bucket | `alpha-dev-514516-tfstate-euw2` (created by `core/`) |
| State prefix | `terraform/bootstrap/workload-identity` |
| Creates | 1 WIF pool, 1 GitHub OIDC provider, 1 `workloadIdentityUser` binding per repo |
| Depends on | `core/` (IAM, STS, IAM Credentials APIs) and `service-accounts/` (SAs exist, `service_accounts` output) |
| Run by | Operator laptop first; GitHub Actions as `svc-tf-bootstrap` (OIDC verified by the smoke test on 2026-12-03) |

> Run the steps **one at a time** and review every `plan` before applying.
> This root is the **last** of the three bootstrap roots. Apply order: `core` → `service-accounts` → `workload-identity`.

---

## How it works

```
GitHub Actions job ──(OIDC token)──► STS ──► Pool "iac-github-pool"
                                              └─ Provider "github-provider"
                                                   • issuer: token.actions.githubusercontent.com
                                                   • condition: repository_owner == "VishnuGettam"
                                       ──(federated token)──► impersonate the repo's own SA
                                                              (roles/iam.workloadIdentityUser)
                                       ──(access token)──► GCP APIs with that SA's roles
```

1. The workflow asks GitHub for a signed OIDC token.
2. STS checks it against the provider: issuer, attribute mapping and the owner condition.
3. STS returns a short-lived federated token.
4. The workflow impersonates **its own** service account. This works only if that SA has a `workloadIdentityUser` binding for the repo.
5. GCP returns an access token. The pipeline runs with that SA's roles. No keys are stored anywhere.

## Repo → service account mapping

| Key | Repository | Service account |
| --- | --- | --- |
| `bootstrap` | `VishnuGettam/vg-cloudlabs-gcp-bootstrap` | `svc-tf-bootstrap@alpha-dev-514516.iam.gserviceaccount.com` |
| `identity` | `VishnuGettam/vg-cloudlabs-gcp-identity` | `svc-iam-grp-creator@alpha-dev-514516.iam.gserviceaccount.com` |
| `access` | `VishnuGettam/vg-cloudlabs-gcp-access` | `svc-iam-acl-grantor@alpha-dev-514516.iam.gserviceaccount.com` |

Each repo can impersonate **only its own** SA.

## Resources

| Resource | ID / name | Protection |
| --- | --- | --- |
| `google_iam_workload_identity_pool.github` | `iac-github-pool` | `prevent_destroy` |
| `google_iam_workload_identity_pool_provider.github` | `github-provider` | `prevent_destroy` |
| `google_service_account_iam_member.wif_user` | `<key>\|<owner/repo>` | – |

**Provider settings**

| Setting | Value |
| --- | --- |
| Issuer | `https://token.actions.githubusercontent.com` |
| Attribute condition | `assertion.repository_owner == "VishnuGettam"` |
| Attribute mapping | `google.subject`, `attribute.repository`, `attribute.repository_owner`, `attribute.ref`, `attribute.actor` |

**Full provider name** (used by `google-github-actions/auth`):

```
projects/866498288421/locations/global/workloadIdentityPools/iac-github-pool/providers/github-provider
```

## Files

| File | What it holds |
| --- | --- |
| `versions.tf` | Terraform `~> 1.16`, Google provider `~> 8.0` |
| `providers.tf` | Provider with project and `default_labels` |
| `backend.tf` | Empty `gcs` backend |
| `backend.hcl` | Bucket and prefix for this root |
| `variables.tf` | `project_id`, `state_bucket_name`, `github_owner`, `labels`, `github_repositories`. No defaults |
| `terraform.tfvars` | All values for this environment |
| `locals.tf` | `terraform_remote_state` for `service-accounts`, and the flattened `wif_bindings` map |
| `workload_identity.tf` | Pool and provider |
| `iam.tf` | `wif_user` bindings (repo → its own SA) |
| `outputs.tf` | `workload_identity_provider`, `github_actions_config` |

---

## 1. Authentication

```powershell
gcloud auth application-default login
gcloud auth application-default set-quota-project alpha-dev-514516
```

Sign in as `admin@vg-cloudlabs.in`. Re-run `set-quota-project` after every new login.

## 2. Prerequisites check

```powershell
# APIs from core
gcloud services list --enabled --project=alpha-dev-514516 `
  --filter="config.name:(iam.googleapis.com sts.googleapis.com iamcredentials.googleapis.com)"

# Service accounts from service-accounts
terraform -chdir=service-accounts output service_accounts
```

All three APIs must be listed, and the output must show `bootstrap`, `identity` and `access`.

## 3. Init, plan and apply

The bucket already exists, so this root starts on the GCS backend directly. No override file and no state migration.

```powershell
terraform -chdir=workload-identity init "-backend-config=backend.hcl"
terraform -chdir=workload-identity fmt
terraform -chdir=workload-identity validate
terraform -chdir=workload-identity plan -out tfplan
```

**Checkpoint:** `Plan: 5 to add, 0 to change, 0 to destroy`

| Resource | Count |
| --- | --- |
| `google_iam_workload_identity_pool.github` | 1 |
| `google_iam_workload_identity_pool_provider.github` | 1 |
| `google_service_account_iam_member.wif_user` | 3 |

Check that every binding key pairs the matching SA and repo:

```
wif_user["bootstrap|VishnuGettam/vg-cloudlabs-gcp-bootstrap"]
wif_user["identity|VishnuGettam/vg-cloudlabs-gcp-identity"]
wif_user["access|VishnuGettam/vg-cloudlabs-gcp-access"]
```

```powershell
terraform -chdir=workload-identity apply tfplan
Remove-Item workload-identity\tfplan -ErrorAction SilentlyContinue
```

> Quote every `-backend-config` and `-var-file` argument: PowerShell splits unquoted arguments that contain a dot.

---

## 4. Verify

```powershell
# Outputs for GitHub
terraform -chdir=workload-identity output github_actions_config

# Pool and provider
gcloud iam workload-identity-pools describe iac-github-pool `
  --location=global --project=alpha-dev-514516 --format="table(name,state)"

gcloud iam workload-identity-pools providers describe github-provider `
  --workload-identity-pool=iac-github-pool --location=global --project=alpha-dev-514516 `
  --format="yaml(name,state,attributeCondition,attributeMapping,oidc.issuerUri)"

# Bindings on each SA
foreach ($sa in "svc-tf-bootstrap","svc-iam-grp-creator","svc-iam-acl-grantor") {
  Write-Host "`n== $sa" -ForegroundColor Cyan
  gcloud iam service-accounts get-iam-policy "$sa@alpha-dev-514516.iam.gserviceaccount.com" `
    --format="table(bindings.role,bindings.members)"
}

# State file
gcloud storage ls gs://alpha-dev-514516-tfstate-euw2/terraform/bootstrap/workload-identity/
```

| Check | Expected |
| --- | --- |
| `github_actions_config` | `bootstrap`, `identity`, `access`, each with its repo, SA email and provider name |
| Pool / provider | `state: ACTIVE` |
| Provider condition | `assertion.repository_owner == "VishnuGettam"` |
| SA policies | Each SA has `roles/iam.workloadIdentityUser` for `principalSet://…/attribute.repository/VishnuGettam/<its-own-repo>` only |
| `storage ls` | `default.tfstate` |

---

## 5. GitHub repository variables

These are identifiers, not credentials, so store them as **Variables**, not Secrets.

```powershell
$wif = "projects/866498288421/locations/global/workloadIdentityPools/iac-github-pool/providers/github-provider"

# bootstrap
gh variable set GCP_WIF_PROVIDER --repo VishnuGettam/vg-cloudlabs-gcp-bootstrap --body $wif
gh variable set GCP_SA_EMAIL     --repo VishnuGettam/vg-cloudlabs-gcp-bootstrap --body "svc-tf-bootstrap@alpha-dev-514516.iam.gserviceaccount.com"

# identity
gh variable set GCP_WIF_PROVIDER --repo VishnuGettam/vg-cloudlabs-gcp-identity --body $wif
gh variable set GCP_SA_EMAIL     --repo VishnuGettam/vg-cloudlabs-gcp-identity --body "svc-iam-grp-creator@alpha-dev-514516.iam.gserviceaccount.com"

# access
gh variable set GCP_WIF_PROVIDER --repo VishnuGettam/vg-cloudlabs-gcp-access --body $wif
gh variable set GCP_SA_EMAIL     --repo VishnuGettam/vg-cloudlabs-gcp-access --body "svc-iam-acl-grantor@alpha-dev-514516.iam.gserviceaccount.com"

# verify
gh variable list --repo VishnuGettam/vg-cloudlabs-gcp-bootstrap
```

Set the identity and access variables once those repos exist on GitHub.

**Checking the identity inside a workflow:** `google-github-actions/auth` points gcloud at a credentials file, so `gcloud auth list` shows *No credentialed accounts* even when auth works. Ask Google instead:

```bash
TOKEN=$(gcloud auth print-access-token)
curl -s "https://oauth2.googleapis.com/tokeninfo?access_token=${TOKEN}" | jq -r '.email'
```

This forces the full exchange (GitHub OIDC → STS → impersonation) and prints the service account the token belongs to.

**Minimum workflow settings** for any repo using these variables:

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

---

## 6. Day-2 changes

After GitHub Actions is set up, **all changes go through a pull request**.

| Change | Where | Expected plan |
| --- | --- | --- |
| Add a new repo for an existing SA | add it to that key's list in `github_repositories` | `1 to add` |
| Add a new pipeline (new SA) | 1) add SA and roles in `service-accounts/`, apply; 2) add the key and repo in `github_repositories` here | `1 to add` |
| Remove a repo's access | remove it from the list | `1 to destroy` (that binding only) |
| Change the attribute mapping or condition | `workload_identity.tf` | in-place update of the provider |
| Rename the pool or provider ID | **avoid** | replacement, blocked by `prevent_destroy` |

A key in `github_repositories` that doesn't exist in the `service_accounts` output fails at plan with an "invalid key" error.

## 7. New environment (QA)

1. Apply `core/` and `service-accounts/` for the QA project first.
2. Set the QA `project_id`, `state_bucket_name`, `labels`, `github_owner` and `github_repositories` in this root's tfvars.
3. Create a QA `backend.hcl` with the QA bucket name.
4. Run sections 1 to 5. The QA provider name contains the **QA project number**, so update the GitHub variables accordingly, e.g. in a `qa` GitHub environment.

## 8. Troubleshooting

| Symptom | Cause / fix |
| --- | --- |
| `Unsupported attribute` on `service_accounts` | `service-accounts/` not applied, or its output was renamed |
| `Invalid index` on `local.service_accounts[...]` | A `github_repositories` key doesn't match a `service_accounts` key |
| `409` pool already exists | A pool with this ID was deleted in the last 30 days (soft delete); undelete it or use a new ID |
| Plan wants to destroy the pool or provider | The ID changed; revert it (`prevent_destroy` blocks the destroy) |
| Pipeline: `Unable to get ACTIONS_ID_TOKEN_REQUEST_URL` | `permissions: id-token: write` missing from the workflow |
| Pipeline: `rejected by the attribute condition` | The repo owner doesn't match `github_owner` (check spelling and case) |
| Pipeline: `Permission 'iam.serviceAccounts.getAccessToken' denied` | No `wif_user` binding for that repo on that SA; check the repo name in `github_repositories` |
| Pipeline: `403` right after apply | IAM propagation can take up to ~5 minutes; retry before debugging |
| Pipeline: `403` on state | That SA's `state_prefix` in `service-accounts/` doesn't match the backend prefix |
| Pipeline: `gcloud auth list` shows *No credentialed accounts* | Expected with `auth@v3` (credential-file override) – verify with `tokeninfo` (section 5) |
| `workflow_dispatch` workflow can't be triggered | The workflow file must exist on the default branch (`main`) |

## Break-glass

If WIF breaks and the pipeline is locked out, recover from the operator laptop as `admin@vg-cloudlabs.in` (sections 1 and 3).
**Never** create service-account keys as a workaround.

## Do not

- Create service-account keys; pipelines log in only through OIDC.
- Store the provider name or SA emails as Secrets; they are plain Variables.
- Loosen the attribute condition (e.g. remove the owner check).
- Bind a repo to another repo's service account.
- Commit or share `*.tfstate*`, `tfplan` or `.terraform/`.

## Next

GitHub Actions for `vg-cloudlabs-gcp-bootstrap`:
1. ✅ Smoke test (`.github/workflows/oidc-smoke-test.yml`) – passed on 2026-12-03: identity verified, `core`, `service-accounts` and `workload-identity` plan with **no changes**.
2. Full workflow: plan all three roots on pull requests; apply them in order on `main` behind the `bootstrap-apply` environment with required approval.
