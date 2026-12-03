# Customer onboarding guide: from template to first promoted report

Follow this guide to install the template in your own GitHub organisation and Fabric tenant. It ends with one test report promoted through **dev → test (UAT) → prod** by the pipeline. Follow the steps in order and copy the commands as they are; replace only the `<…>` values. [RUNBOOK.md](RUNBOOK.md) explains why things are set up this way.

The test report is the unit `src/data-visualization/deployment-poc/`, called *Test Report for Power BI Deployment POC*. It was converted from a `.pbix` and has already been promoted live through these pipelines once (RUNBOOK §8). The guide adds it in a pull request, exactly as a report developer would add a new report.

```mermaid
flowchart LR
  A[0. Prerequisites] --> B[1. Prepare the template]
  B --> C[2. Create the GitHub repo]
  C --> D[3. Fabric workspaces and access]
  D --> E[4. Entra federated credentials]
  E --> F[5. Configure the repo, dry-run mode]
  F --> G[6. Dry-run smoke test]
  G --> H[7. Go live with the test report]
  H --> I[8. Data source and clean-up]
  I --> J[9. Onboard real reports]
```

Plan on about half a day if the roles below are available. Most delays come from waiting on access requests.

---

## 0. Prerequisites

### People and roles

| Who | Needed for | Steps |
|---|---|---|
| GitHub organisation admin | Create the repo and teams; run the setup script | 2, 5 |
| Fabric administrator | Tenant setting for service principals | 3 |
| Workspace admin (test and prod workspaces) | Grant the service principals access | 3 |
| Owner of the app registration, or Entra *Application Administrator* | Add federated credentials | 4 |
| Azure contributor on the Fabric capacity (F SKU only) | Resume a paused capacity | 3 |
| Two people in GitHub | One opens the PR; the other reviews it and approves prod | 6, 7 |

### Licensing

- **GitHub Team or Enterprise** is needed for a **private** repo. The branch rulesets and the prod *required reviewers* rule are refused on the Free plan. If you only want to prove the pipelines first, a public sandbox repo works on Free.
- The test and prod workspaces must be on a **Fabric or Premium capacity**, and the capacity must be **running**.

### Tools on the admin workstation

```powershell
winget install --id Git.Git -e
winget install --id GitHub.cli -e
winget install --id Microsoft.AzureCLI -e
winget install --id Python.Python.3.12 -e      # 3.11 or later
git config --global core.longpaths true         # report folders have long paths
```

Open a new terminal, then sign in:

```powershell
gh auth login                # as the GitHub org admin
az login --tenant <tenant-id>
```

### Values worksheet

Fill this in as you go. Every later step uses these values.

| Name | Example | Where it comes from | Your value |
|---|---|---|---|
| `REPO` | `abcbs/powerbi-reports` | Step 2 | |
| `TENANT_ID` | GUID | `az account show --query tenantId -o tsv` | |
| `TEST_WS` / `PROD_WS` | GUIDs | Step 3.1 | |
| `DEV_WS` | GUID (optional) | Step 3.1 | |
| `SP_APP_ID` (per env, or one shared for the pilot) | GUID | Step 3.2 | |
| `RELEASE_APPROVERS` | `team:abcbs/powerbi-release-approvers` | Step 2 | |

---

## 1. Prepare the template on your workstation

1. Copy the `pbi-promotion-template` folder to a short path, for example `C:\src\powerbi-reports`, and open PowerShell 7 there.
   ```powershell
   cd C:\src\powerbi-reports
   Get-ChildItem -Recurse | Unblock-File        # files copied from email or Teams are blocked by Windows
   ```
2. Check that the template works on your machine. This takes about 3 minutes.
   ```powershell
   python -m venv .venv
   .venv\Scripts\pip install -r scripts\requirements-dev.txt
   $env:PYTHONPATH = "scripts"
   .venv\Scripts\python -m pytest tests -q -p no:cacheprovider
   ```
   All tests should pass. The tests use their own frozen copy of the samples in `tests/fixtures/`, so the next step does not affect them.
3. Remove the sample units. Keep the test report, but move it out of `src/`, because step 6 adds it back in a pull request.
   ```powershell
   Remove-Item -Recurse -Force src\data-visualization\claims-summary, src\data-visualization\executive-kpis, src\data-science\member-engagement
   Move-Item src\data-visualization\deployment-poc ..\deployment-poc
   ```
4. Point the configuration at your organisation:
   - **`.github/CODEOWNERS`:** replace every `ORG` with your GitHub organisation name.
   - **`config/teams.json`:**
     - replace `@ORG/` in each `reviewers` value;
     - put the `TEST_WS` and `PROD_WS` values from step 3.1 into `data-visualization.workspaces`;
     - leave `dev` as the all-zeros placeholder unless you turn on dev auto-deploy.
   - **`config/parameter.yml`:** delete the two sample `find_replace` entries, which use `dev-sql.abcbs.example` and `FinanceDev`, and leave the list empty (`find_replace: []`). Add real entries when your first real models need them (RUNBOOK §2.2).
5. Validate the result locally:
   ```powershell
   .venv\Scripts\python -m pbi_promote validate-repo --codeowners .github/CODEOWNERS
   ```
   Expected: `No problems found.` (exit code 0).

> You can do steps 1.4 and 1.5 after step 3 if you do not have the workspace GUIDs yet. In that case, put them in through a platform PR later.

## 2. Create the GitHub repository and teams

1. Create the teams named in CODEOWNERS and `teams.json`, plus the release approvers. In **Org → Teams → New team**, create:
   - `pbi-platform-admins`;
   - `data-visualization-reviewers` and `data-science-reviewers`;
   - `powerbi-release-approvers`.

   Add at least two people overall, so that one person can review another's PR.
2. Create the private repo and push the template:
   ```powershell
   git init -b main
   git add -A
   git commit -m "Initial import of Power BI promotion template"
   gh repo create <REPO> --private --source . --push
   ```
   `.gitignore` already excludes `.venv/`.
3. Give the teams access in **Repo → Settings → Collaborators and teams**:
   - `pbi-platform-admins`: *Admin*;
   - the reviewer teams and release approvers: *Write*.

> **Expected:** this first push starts **Deploy**, which fails at *Plan* with "This push has no previous commit to compare with". Nothing is published. Every later push has a previous commit, so this happens only once.

## 3. Fabric: workspaces, capacity and access

### 3.1 Record the workspace GUIDs
Each workspace ID is the GUID after `/groups/` in the workspace URL. To list all workspaces you can see:
```powershell
az rest --method get --resource https://api.fabric.microsoft.com `
  --url https://api.fabric.microsoft.com/v1/workspaces `
  --query "value[].{name:displayName, id:id, capacity:capacityId}" -o table
```
If a workspace has no `capacity` value, assign it to a capacity in **Workspace settings → License info**.

### 3.2 Service principals
For the pilot, **one** app registration can serve all three environments. In production, use one per environment (RUNBOOK §4).
```powershell
$SP_APP_ID = az ad app create --display-name "svc-pbi-deploy" --query appId -o tsv   # or set it to an existing app's ID
az ad sp create --id $SP_APP_ID | Out-Null                                           # skip if the SP already exists
$SP_OBJECT_ID = az ad sp show --id $SP_APP_ID --query id -o tsv
```
This creates no secret, and none is needed, because step 4 uses OIDC.

### 3.3 Tenant setting (Fabric admin)
In **Admin portal → Tenant settings → Developer settings**, enable **Service principals can use Fabric APIs**. Restrict it to a security group that contains the service principal. The change can take up to 15 minutes to apply.

### 3.4 Workspace access
Add the service principal as **Contributor** on the test and prod workspaces, and on dev if used. Use either method:
- **UI:** go to **Workspace → Manage access → Add people or groups**, search for the app name, and choose *Contributor*.
- **API:** run the following as a workspace admin.
  ```powershell
  @{ principal = @{ id = $SP_OBJECT_ID; type = 'ServicePrincipal' }; role = 'Contributor' } |
    ConvertTo-Json | Set-Content body.json
  foreach ($ws in '<TEST_WS>', '<PROD_WS>') {
    az rest --method post --resource https://api.fabric.microsoft.com `
      --url "https://api.fabric.microsoft.com/v1/workspaces/$ws/roleAssignments" --body '@body.json'
  }
  Remove-Item body.json
  ```
  The principal ID is the service principal's **object ID**, not its app ID. If the API returns *PrincipalAlreadyHasWorkspaceRolePermissions*, the access is already in place.

### 3.5 Capacity running (F SKUs)
A paused capacity makes deployments fail with `ModelOperationFailedDueToInvalidCapacityException`.
```powershell
$cap = az resource list --resource-type Microsoft.Fabric/capacities --query "[?name=='<capacity-name>'].id" -o tsv
az resource show --ids $cap --query properties.state -o tsv                                 # Active or Paused
az resource invoke-action --action resume --ids $cap --api-version 2023-11-01               # if Paused
```

## 4. Entra ID: let GitHub sign in without secrets

Run the script once per environment, as the app owner:
```powershell
foreach ($env in 'test', 'prod') {    # add 'dev' if dev auto-deploy is used
  ./scripts/setup/New-FederatedCredential.ps1 -Repository <REPO> -Environment $env -ClientId $SP_APP_ID
}
```

**Subject format check.** Some organisations and repos issue OIDC tokens with *immutable* subjects, such as `repo:abcbs@123/powerbi-reports@456:environment:prod`. Do the following:
1. Run the loop above anyway.
2. In step 6, if the deploy job's *Azure login* fails with **AADSTS700213 "No matching federated identity record found"**, the error message shows the subject GitHub sent.
3. Rerun the loop with `-ImmutableSubject`, which builds that format from the repo's owner and repository IDs, or pass the exact subject with `-Subject '<value from the error>'`.

The script is idempotent and skips credentials that already exist.

If adding the credential fails with *Insufficient privileges*, you are not an owner of the app registration. Ask an owner or an Application Administrator to run it. If your policy does not allow federated credentials, see RUNBOOK §4.

## 5. Configure the repository (dry-run mode)

```powershell
./scripts/setup/Initialize-GitHubRepo.ps1 -Repository <REPO> -TenantId <TENANT_ID> `
    -DevClientId $SP_APP_ID -TestClientId $SP_APP_ID -ProdClientId $SP_APP_ID `
    -ProdReviewers '<RELEASE_APPROVERS>' -DryRun
```

This creates:
- the `dev`, `test` and `prod` environments, with branch policies and the per-environment `AZURE_*` variables;
- prod's required reviewers;
- `DEPLOY_DRY_RUN=true`;
- the rulesets that protect `main` and enforce work-item branch names;
- squash-only merges.

Run it with `-WhatIf` first if you want to preview the changes. On the Free plan, it reports that rulesets and reviewers need a paid plan and continues without them.

For the pilot only, you can add `-AllowSelfReview` so that the same person can merge and approve prod. Rerun the script without it before go-live.

## 6. Smoke test in dry-run mode

Here a developer adds the test report through the normal process. Nothing is published yet.

```powershell
git switch -c STRY0000001-deployment-poc
Move-Item ..\deployment-poc src\data-visualization\deployment-poc
git add src/data-visualization/deployment-poc
git commit -m "STRY0000001: Add Deployment POC test report"
git push -u origin STRY0000001-deployment-poc
gh pr create --title "STRY0000001: Add Deployment POC test report" --body "Onboarding smoke test" --base main
```
Use a real STRY, RITM or INC number if you have one.

| Check | Expected |
|---|---|
| PR checks: **Validate pull request** and **Platform CI** | Both ✅. The validation summary lists `data-visualization/deployment-poc`. |
| Review | A member of `data-visualization-reviewers` approves the PR, as code owner. Then **Squash and merge**. |
| **Actions → Deploy** run for the merge | *Plan* lists only that unit. *Test (UAT)* runs in **Dry run** mode. *Prod* waits for approval. |
| Prod approval | A release approver opens the run and selects **Review deployments → prod → Approve**. *Prod* finishes in **Dry run**. |

If *Azure login* fails, see the subject format check in step 4.

## 7. Go live with the test report

1. Turn off dry-run mode:
   ```powershell
   gh variable set DEPLOY_DRY_RUN --body false --repo <REPO>
   ```
2. Promote the test report. It is already on `main`, so run Deploy manually instead of making another change:
   ```powershell
   gh workflow run deploy.yml --repo <REPO> -f units=data-visualization/deployment-poc -f include_prod=true -f dry_run=false
      Start-Sleep 5   # give GitHub time to register the new run
   gh run watch --repo <REPO> (gh run list --repo <REPO> --workflow deploy.yml --limit 1 --json databaseId -q '.[0].databaseId')
   ```
3. Approve **prod** when *Test (UAT)* is green. You can do this in the UI, as in step 6, or from the CLI:
   ```powershell
   $run = gh run list --repo <REPO> --workflow deploy.yml --limit 1 --json databaseId -q '.[0].databaseId'
   $envId = gh api repos/<REPO>/environments/prod --jq .id
   gh api -X POST repos/<REPO>/actions/runs/$run/pending_deployments -F "environment_ids[]=$envId" -f state=approved -f comment="Onboarding smoke test"
   ```
4. Verify that the items exist in both workspaces:
   ```powershell
   foreach ($ws in '<TEST_WS>', '<PROD_WS>') {
     az rest --method get --resource https://api.fabric.microsoft.com `
       --url "https://api.fabric.microsoft.com/v1/workspaces/$ws/items" `
       --query "value[?starts_with(displayName,'Test Report')].{type:type, name:displayName}" -o table
   }
   ```
   Expected in each workspace: one `Report` and one `SemanticModel` named *Test Report for Power BI Deployment POC*. Each run also uploads a deployment report artifact and writes a job summary.

> Lines starting with `::error::` inside a deploy log's script listing are echoed source code, not errors. Judge the run by the step and job status.

## 8. After the first deploy

- **Data source.** The test model reads `TestDataForPromotionPOC.xlsx` from a path on the author's PC. It deploys correctly, but it cannot refresh in the service, so its visuals are empty.
  - To see data, either:
    - copy the workbook to SharePoint or OneDrive and change the source; or
    - use a gateway data source and bind it with `semantic_model_binding` in `config/parameter.yml`.
  - Then set credentials under **Semantic model → Settings → Data source credentials** in each workspace.
- **Pause the capacity** when you finish, if it is an F SKU used only for testing:
  ```powershell
  az resource invoke-action --action suspend --ids $cap --api-version 2023-11-01
  ```
- **Retire the test report when you are done.**
  1. Delete `src/data-visualization/deployment-poc` in a PR.
  2. A workspace admin deletes the two items in test and prod. The pipeline never deletes anything.

  Keeping it is also fine: it is a handy canary for future pipeline changes.
- **Go-live hardening:**
  - rerun `Initialize-GitHubRepo.ps1` without `-DryRun` and without `-AllowSelfReview`;
  - move to one service principal per environment if required;
  - review RUNBOOK §9 (limitations).

## 9. Onboard real teams and reports

| Task | Where |
|---|---|
| Add a team: `teams.json` entry, CODEOWNERS line, workspace access | RUNBOOK §6 *Onboard a team* |
| Bring an existing `.pbix` into `src/`, with or without Power BI Desktop | RUNBOOK §6 *Onboard an existing report* |
| Day-to-day changes by report developers | [developer-guide.md](developer-guide.md) |
| Environment-specific values such as servers and connections | `config/parameter.yml`, RUNBOOK §2.2 |
| Redeploy, roll back, hotfix | RUNBOOK §6 |

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| First push: Deploy fails with "no previous commit to compare with" | The first commit of a new repo has nothing to diff against | Expected. Nothing was published. |
| `AADSTS700213 No matching federated identity record found` | The OIDC subject does not match the federated credential | Step 4: rerun with `-ImmutableSubject` or `-Subject '<value from error>'`. Check that the job's environment name matches. |
| *Azure login*: "Not all values are present. Ensure 'client-id' and 'tenant-id' are supplied." | `AZURE_CLIENT_ID` / `AZURE_TENANT_ID` variables are not set for that environment | Rerun step 5. Check **Settings → Environments → test/prod → Variables**. |
| `Unauthorized` / `InsufficientPrivileges` from Fabric | The SP is not Contributor on the workspace, or the tenant setting is off or not yet applied | Steps 3.3 and 3.4. Allow 15 minutes after changing the tenant setting. |
| `ModelOperationFailedDueToInvalidCapacityException` | Capacity paused, or the workspace has no capacity | Step 3.5, or assign the workspace to a capacity. |
| "still uses the placeholder workspace ID" | `config/teams.json` has all-zeros GUIDs for that environment | Put in the real GUIDs (platform PR). Dry runs allow placeholders; live runs do not. |
| Prod approval button is greyed out, or "cannot approve your own deployment" | Prevent self-review is on | Another release approver approves, or use `-AllowSelfReview` for the pilot only. |
| Ruleset or reviewer API calls refused (HTTP 403/422) by the setup script | Private repo on the Free plan | Upgrade to Team or Enterprise, or use a public sandbox for the pilot. |
| `Filename too long` on clone or checkout (Windows) | Deep PBIR paths | `git config --global core.longpaths true` and a short clone path. |
| "Item name '…' not found in the repository directory" warnings | Sample `parameter.yml` entries for reports that do not exist | Harmless; the pipeline prunes them per deploy. Remove the sample entries (step 1.4). |
| Visuals empty after deploy | Data source not reachable from the service, or credentials not set | Step 8 *Data source*. |
| Local `pbi_promote` run on Windows ends with `'charmap' codec can't encode characters` | An older copy of the template; the console code page cannot print emoji | Update `scripts/pbi_promote/cli.py` from the template, or set `$env:PYTHONIOENCODING='utf-8'`. |
| PR validation: branch or title errors | Naming rules | [developer-guide.md](developer-guide.md) step 7 table. |
