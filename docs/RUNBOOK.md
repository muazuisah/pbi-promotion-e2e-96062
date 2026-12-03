# Power BI selective promotion runbook

**Audience:** ABCBS Power BI platform admins, team reviewers and report developers
**Source:** Biweekly ABCBS & MSFT Power BI EDE Sync, 4 Nov 2026 (Leighton, Nathaniel, Trenton, Muazu)
**Status:** Draft for review at the next working session

This runbook covers the approach agreed in the meeting and how to set it up using the template in this repository. Developers can skip to the [developer guide](developer-guide.md).

---

## 1. What was agreed

| Topic | Decision | Implemented by |
|---|---|---|
| Promotion scope | Promote individual **units** (one report + its semantic model, or a small report group that shares a model) from dev → test (UAT) → prod. Never the whole repository. | `pbi_promote plan` works out the changed units. `deploy` publishes only those units. |
| Workspaces | Each team has its own dev, test and prod workspaces. Every team uses the same three environments. | `config/teams.json` |
| Repository | One organisation-wide repository. Each team has a folder under `src/<team>/<unit>/`. `config/`, `scripts/`, `tests/`, `docs/` and `.github/` are owned centrally. | Folder layout, `CODEOWNERS` |
| Access | Developers change only their own team's folder. The platform team owns pipelines and config, so developers cannot accidentally break deployments. | `CODEOWNERS`, main-branch ruleset, PR validation |
| Branching | Branch names use the work item ID: `STRY…`, `RITM…` or `INC…`. The PR title starts with the same ID for audit purposes. | Branch-naming ruleset, PR validation |
| Approval | A designated reviewer from the team approves and merges the PR. Prod deployments need approval from release approvers. | Code owner review, `prod` environment reviewers |
| Independent releases | One team's release does not wait for other teams. | Changed-units-only plan, one team per PR |
| Identities | Reuse the existing dev, test and prod service principals. Per-team service principals are Phase 2. | One SP per GitHub environment, using OIDC |
| Adoption | Live in 1–2 months. Start with new or actively developed reports. No mass migration. | Units are opted in by adding their folder |

> "Rhythm" in the meeting recap is read as **RITM** (ServiceNow requested item). If that is wrong, change `branchNamePattern` in `config/governance.json` and the ruleset include list.

## 2. How it works

```mermaid
flowchart LR
    dev[Developer<br/>branch STRY0012345-claims-trend] -->|"PR: 'STRY0012345: Add claims trend'"| pr{PR validation<br/>+ Platform CI}
    pr -->|team reviewer approves<br/>squash merge| main[(main)]
    dev -. optional DEV_AUTO_DEPLOY .-> devws[Team DEV workspace]
    main -->|Deploy workflow:<br/>changed units only| test[Team TEST / UAT workspace]
    test -->|prod environment approval| prod[Team PROD workspace]
    admin[Platform admin] -->|Run workflow:<br/>units=team/unit| test
```

1. The developer creates a branch named after the work item, for example `STRY0012345-claims-trend`. They save the report from Power BI Desktop as a project (`.pbip`) into `src/<team>/<unit>/` and test it in the team's dev workspace.
2. The developer opens a PR whose title starts with the same ID. **PR validation** checks:
   - the branch name and PR title;
   - that only one team's folder changed;
   - that platform and team files aren't mixed in one PR;
   - unit structure: `.platform` files, report-to-model links, no `.pbix` or caches, and unique names and logical IDs.
3. A code owner, the team's designated reviewer, approves. The PR is squash-merged, so each commit on `main` is one work item.
4. **Deploy** runs on the merge commit. It finds the units that the commit changed and publishes **only those items** to the team's **test** workspace. It then waits for approval on the **prod** environment and publishes the same items to prod.
5. Each run uploads a JSON deployment report and writes a summary on the run page. Together these give the audit trail: work item → PR → commit → run → items.

### 2.1 What a "unit" is

```
src/
  data-visualization/              <- team (key in config/teams.json, has its own workspaces)
    claims-summary/               <- unit: promoted as a whole
      Claims Summary.pbip
      Claims Summary.Report/
      Claims Summary.SemanticModel/
    executive-kpis/               <- unit with a report group sharing one model
      Executive KPIs - Overview.Report/
      Executive KPIs - Trends.Report/
      Executive KPIs.SemanticModel/
```

- A report and the semantic model it uses (`byPath`) must be in the **same unit**, so they always move together. Validation enforces this.
- A report that connects to a model in **another** unit, or to a model outside Git (`byConnection`), gets a warning. Its connection is not rewritten for each environment unless `config/parameter.yml` handles it.
- When any file in a unit changes, the whole unit is published. Other units of the same team are **not** sent to Fabric. The fake-Fabric integration test checks this.
- Items in the workspace that are not in the unit are never touched. The deploy code has no unpublish or delete step.

### 2.2 Environment-specific values

`config/parameter.yml` is a standard [fabric-cicd parameter file](https://microsoft.github.io/fabric-cicd/latest/how_to/parameterization/). Use it for values such as server names and database names. Filter entries by `item_type` and `item_name`, **not** `file_path`, because units are staged in a temporary folder before publishing.

With a selective deploy, `pbi_promote` writes a per-deploy copy of `parameter.yml` that keeps only the `item_name` values present in that deploy and drops entries that name none of them. Without this, fabric-cicd 1.4.0 logs `[error] Item name '…' not found in the repository directory` and `replacement will be skipped` for items that are simply not part of the deploy. The `item_name` value must match the item's `displayName` in its `.platform` file. `tests/test_fabric_cicd_integration.py` checks that a claims-only publish applies `FinanceTest` and logs neither message.

### 2.3 Concurrent merges (important)

The Deploy workflow deliberately has **no concurrency group**. GitHub keeps only one *pending* run per group and cancels the others. During end-to-end testing this silently dropped a queued run, which would have lost a merged change.

Runs may therefore overlap. Each deploy job (test and prod) checks `origin/main` first. If a **newer commit** on `main` has changed a unit, the older run skips that unit and logs a warning, because the newer commit's run deploys it. An older run therefore never overwrites newer content.

What this means for approvers:

- If merge B lands while merge A waits for prod approval, approving A skips the units that B also changed. Approve **B's** run to ship them.
- If the newer run fails, re-run it, or start Deploy manually for the unit. The older run did not deploy that unit.

## 3. Repository and access model

| Path | Owner (CODEOWNERS) | Who changes it |
|---|---|---|
| `src/<team>/` | `@ORG/<team>-reviewers` | Team developers, through a PR |
| `config/`, `scripts/`, `tests/`, `docs/`, `.github/`, everything else | `@ORG/pbi-platform-admins` | Platform team only |

Branch protection comes from two rulesets in `.github/rulesets/`, applied by the setup script:

- **protect-main.json** applies to `main`:
  - PR required, with 1 approval and **code owner review**;
  - stale approvals are dismissed, and the last push must be approved by someone else;
  - conversations must be resolved; merges are **squash only** with linear history;
  - force-push and deletion are blocked;
  - required checks **Validate pull request** and **Platform CI**, and the branch must be up to date.
- **branch-naming.json**: new branches must match `STRY*`, `RITM*` or `INC*`. `main` and `dependabot/**` are exempt. PR validation applies the exact pattern: 7 digits, then an optional lowercase suffix.

Limits of folder-level access in GitHub:

- GitHub cannot stop someone with write access from *pushing* a branch that touches another team's folder.
- What it does stop is **merging** that branch without approval from the owning code owners. PR validation also fails any PR that spans teams or mixes platform and team files.
- Repository permissions should be **Write** for developers and **Maintain/Admin** for the platform team only.

## 4. Service principals and authentication

There is one service principal per environment, reusing the existing dev, test and prod SPs. GitHub signs in with **OIDC workload identity federation**, so no client secret is stored.

| GitHub environment | SP | Federated credential subject | Must be Contributor (or Member) on |
|---|---|---|---|
| `dev` | existing dev SP | `repo:<org>/<repo>:environment:dev` | every team's **dev** workspace |
| `test` | existing test SP | `repo:<org>/<repo>:environment:test` | every team's **test** workspace |
| `prod` | existing prod SP | `repo:<org>/<repo>:environment:prod` | every team's **prod** workspace |

- The subject is tied to the environment. Only jobs that passed that environment's protection rules can get a prod token: prod reviewers, and the `main`-only branch policy.
- If OIDC is not allowed, add an `AZURE_CLIENT_SECRET` **environment secret**. The code tries credentials in this order:
  1. client secret;
  2. GitHub OIDC;
  3. Azure CLI (for local use).

Fabric tenant settings that must be enabled for the SPs, ideally scoped to a security group that contains them:

- *Service principals can use Fabric APIs*, formerly *Allow service principals to use Power BI APIs*.
- If the semantic models are refreshed by the SP or use its credentials, also configure the data source connections and gateway bindings. Use `semantic_model_binding` in `parameter.yml`.

## 5. Implementation checklist

> For copy-paste commands for every step, using the `deployment-poc` test report as the first deployment, see the **[Customer onboarding guide](CUSTOMER-ONBOARDING.md)**. This section is the summary checklist.

The steps are in order. Steps 1–3 can be done in parallel by different people.

**1. GitHub (org admin)**
- [ ] Create the repository, for example `abcbs/powerbi-reports`. Copy this template into it.
- [ ] Confirm the plan. Rulesets and environment required reviewers on a **private** repo need **GitHub Team or Enterprise**. On the Free plan both API calls are refused, which was verified during testing.
- [ ] Create the teams `pbi-platform-admins`, one `<team>-reviewers` per Power BI team, and a release-approvers team for prod.
- [ ] Replace `ORG` in `.github/CODEOWNERS` and the `reviewers` values in `config/teams.json`.

**2. Fabric / Power BI (Fabric admin)**
- [ ] For each team, confirm or create its dev, test and prod workspaces, and record their GUIDs in `config/teams.json`.
- [ ] Add the dev, test and prod SPs as **Contributor** on the matching workspaces.
- [ ] Enable the service principal tenant setting for the SPs' security group.

**3. Entra ID (app registration owner)**
- [ ] For each environment, run:
  ```powershell
  ./scripts/setup/New-FederatedCredential.ps1 -Repository abcbs/powerbi-reports -Environment prod -ClientId <prod-sp-app-id>   # add -ImmutableSubject if the org uses immutable OIDC subjects
  ```

**4. Configure the repository** (platform admin, `gh` signed in as a repo admin)
```powershell
./scripts/setup/Initialize-GitHubRepo.ps1 -Repository abcbs/powerbi-reports `
    -TenantId <tenant-guid> -DevClientId <dev-app-id> -TestClientId <test-app-id> -ProdClientId <prod-app-id> `
    -ProdReviewers 'team:abcbs/powerbi-release-approvers' -DryRun
```
- The script is idempotent and supports `-WhatIf`.
- `-DryRun` sets `DEPLOY_DRY_RUN=true`. Pipelines then run every check and stage every unit, but publish nothing.
- `-EnableDevAutoDeploy` lets work branches deploy to dev from Actions. Without it, developers publish to dev from Desktop or Fabric Git integration.
- If Windows blocks the downloaded scripts, run `Get-ChildItem -Recurse scripts\setup | Unblock-File`.

**5. Prove it in dry-run mode**
- [ ] Open a test PR from a `STRY…` branch that changes one sample unit. Validation passes, and the summary lists the unit.
- [ ] Merge it. Deploy shows *Dry run* for test and prod and lists only that unit.
- [ ] Run **Deploy** manually with `units=data-visualization/*` and `include_prod=false`.

**6. Go live**
- [ ] Replace the sample units in `src/` with the first real units.
- [ ] Set the repo variable `DEPLOY_DRY_RUN` to `false`, or rerun the setup script without `-DryRun`. Live deploys refuse placeholder workspace GUIDs.
- [ ] Merge the first real change and confirm the items in the test and prod workspaces.

## 6. Admin procedures

### Onboard a team
Do this as one platform PR, with a branch such as `RITM0001234-onboard-claims-team`:
1. Add `config/teams.json` → `"<team-key>": { displayName, reviewers, workspaces: {dev, test, prod} }`. The key must be lowercase and hyphenated and must equal the folder name.
2. Add `.github/CODEOWNERS` → `/src/<team-key>/  @ORG/<team-key>-reviewers`.
3. Create `src/<team-key>/` with its first unit. Alternatively, let the team add it in their first PR. Until then, validation warns that the folder is missing.
4. Grant the three SPs Contributor on the team's three workspaces. Add the developers to the GitHub team.

`validate-repo` (Platform CI) fails if a team folder has no `teams.json` entry or no CODEOWNERS line.

### Onboard an existing report
1. Open the report in Power BI Desktop. Choose **File → Save as → Power BI project (.pbip)** and save it into `src/<team>/<unit>/`.
   - **No Power BI Desktop available?** Import the `.pbix` into a scratch workspace under a temporary name. You can use **Upload** in the service or the Power BI Imports API.
     - Export both items with the Fabric `getDefinition` API: `semanticModels/{id}/getDefinition?format=TMDL` and `reports/{id}/getDefinition?format=PBIR`.
     - Decode each base64 part into `<Name>.SemanticModel/` and `<Name>.Report/`.
     - Set `displayName` in both `.platform` files to the final name and give each a new `logicalId`.
     - Change `definition.pbir` from `byConnection` to `byPath` → `../<Name>.SemanticModel`, and add a `<Name>.pbip`.
     - Delete the temporary items afterwards.
   - Check the model's data sources. A source on someone's PC, such as `File.Contents("C:\Users\...")`, deploys fine but cannot refresh in the service. Move it to a shared location or gateway source and parameterize it in `parameter.yml`.
2. For a report that today uses a live connection to a published model, decide one of the following:
   - bring the model into the same unit, which is recommended; or
   - keep `byConnection` and handle the model ID in `parameter.yml`.
3. The first deploy **creates** the items when no item with the same name and type exists. Otherwise it **updates** the existing item in place, keeping its ID, so links and app references survive. Check the names match the existing items before merging.

### Retire a report
Delete the unit folder in a PR. The pipeline **never deletes** items in Fabric. A workspace admin removes them from the test and prod workspaces after the merge.

### Re-deploy, recover or promote on demand
Go to **Actions → Deploy → Run workflow** on `main`:

| Input | Description |
|---|---|
| `units` | Examples: `data-visualization/claims-summary`, `data-visualization/*`, `data-science/member-engagement, data-visualization/claims-summary` |
| `include_prod` | Untick it to stop after test, for example to refresh UAT only. |
| `dry_run` | Validate and stage only. |

It always deploys the current `main`. Use it to:
- retry after a failed run;
- deploy a unit that was skipped;
- re-sync a workspace after a manual change.

### Roll back or hotfix
Prod should only change through `main`. To roll back, run `git revert` on the bad squash commit in a branch such as `INC0012345-revert-claims` and open a PR. After approval, the merge deploys the reverted content. For an urgent fix, do the same with an `INC…` branch and ask the release approvers to fast-track the prod approval.

### Dashboards and other unsupported items
Dashboards are not supported by Git integration or fabric-cicd, so they stay **manual**. Pin the tiles in each environment after the reports are promoted. Paginated reports, dataflows and other item types are out of scope for Phase 1. Add them to `itemTypes` in `governance.json` only after testing.

### Change pipelines or config
Use a platform PR with a work item branch. Platform PRs must not include `src/` changes, so release them separately. Platform CI runs the test suite and actionlint. Dependabot opens monthly PRs to update the pinned actions and Python packages.

## 7. Pipelines

| Workflow | Trigger | What it does |
|---|---|---|
| `pr-validation.yml` | PR to `main` | Checks naming and scope, then validates the changed units. The validator runs from the **base branch**, so a PR cannot weaken its own checks. Required check. |
| `platform-ci.yml` | every PR to `main` and every push to `main` (no path filter, so the required check always reports) | pytest suite, actionlint (binary checksum verified), `validate-repo` + CODEOWNERS coverage. Required check. |
| `deploy.yml` | push to `main` (`src/**`), or manual | Plans the changed units, then deploys them to **test**, then to **prod** (after approval). |
| `_deploy.yml` | called by the deploy workflows | One environment: checkout of the exact commit, superseded check, fabric-cicd publish, then the report artifact. |
| `deploy-dev.yml` | push to a work branch (`src/**`), opt-in through `DEV_AUTO_DEPLOY` | Deploys the branch's units to the team's dev workspace. |

Security baseline used throughout:
- Actions are pinned to a full commit SHA, and Dependabot keeps them current.
- `permissions` are least privilege, and `id-token: write` is granted only to deploy jobs.
- `persist-credentials: false` is set on every checkout.
- PR data (`${{ }}`) never goes straight into a shell; it is passed through `env:`.
- Every job has a timeout.

`tests/test_workflows.py` enforces all of these, so a later edit that breaks one fails Platform CI.

## 8. Test evidence

| Test | Result |
|---|---|
| Unit and integration tests (`pytest`, 146 tests) on Windows and on Linux in GitHub Actions | All pass |
| fabric-cicd 1.4.0 publish path against a fake Fabric REST API | Only the selected unit is sent. The model is updated before the report is created. The report is rebound to the deployed model ID. `parameter.yml` values are applied. Nothing is deleted, and admin folders are preserved. |
| actionlint 1.7.12 on all workflows | Clean |
| End-to-end on a temporary private GitHub repository, in dry-run mode | See below |

End-to-end scenarios on GitHub:

| Scenario | Result |
|---|---|
| PR `STRY0000001-claims-update` changing one unit | Validation ✅. Dev deploy (dry run) of that unit only. |
| Branch `feature-x`, title "Quick fix" | Validation ❌ (branch and title). The dev deploy is refused. Fixing only the title still fails on the branch name. |
| `RITM…` PR touching two teams | Validation ❌ (one team per PR). The dev deploy is refused. |
| `INC…` PR mixing `config/` and `src/` | Validation ❌ (mixed platform/team change) |
| Merge to `main` | Deploy to test, then prod, of **only** `data-visualization/claims-summary` |
| Manual run `data-visualization/*`, `include_prod=false` | Test only, both data-visualization units |
| Manual run with unknown unit | Fails with `Unit 'data-visualization/nope' does not exist` |
| Three manual runs started together | All three completed, none cancelled. The first design used a concurrency group, which cancelled queued runs, and was replaced. |
| Two merges in quick succession touching the same unit | The older run skipped the unit with a warning. The newer run deployed it to test and prod. |
| Setup script, run twice | Idempotent. On the Free plan it reports that rulesets and prod reviewers need a paid plan. |
| Dependabot PRs | Pass validation (exempt branch), and Platform CI runs |

**Live publish (completed in the Microsoft sandbox):**
- **What was published:** the `data-visualization/deployment-poc` test report, converted from a `.pbix` to PBIP. Both the report and the semantic model were published.
- **Target workspaces:** `fabrictestws` (test), then `fabricprodws` (prod) after approval.
- **Identity:** one service principal (`svc-pbi-deploy`) signed in through OIDC, with an immutable-subject federated credential. No secret was used.
- **Path:** PR #9, then deploy run 46789662047.
- **Customer environment:** still to be done, using the [Customer onboarding guide](CUSTOMER-ONBOARDING.md).
- **Template config:** the workspace GUIDs in `config/teams.json` were reset to placeholders afterwards.

## 9. Known limitations and Phase 2

- **Per-team service principals:** with one SP per environment, any team's pipeline can technically write to any team's workspace in that environment. CODEOWNERS and validation keep a PR within one team. Per-team SPs would also enforce this at the Fabric level.
- **Branch push control:** GitHub controls merges, not which folders a developer can push to on their own branch (see §3).
- **Dashboards:** promoted manually (see §6).
- **Deletions:** never automated. This is on purpose, to protect against accidental data loss.
- **Approvals:** the test environment has no reviewers by default, so a merge goes straight to UAT. Add `-TestReviewers` if UAT should also be gated.
- **ServiceNow:** branch and PR names already carry the work item ID. Phase 2 could:
  - look up the item and check its state;
  - post deployment results back to the item;
  - trigger prod approval from a change record.

## 10. Questions for the working session

1. Confirm that **RITM** is what "Rhythm" meant, and that 7 digits is the right ID length.
2. Who are the prod **release approvers**? Should UAT (test) also need approval?
3. Should dev deploys come from GitHub (`DEV_AUTO_DEPLOY`), or should developers keep publishing from Desktop or Fabric Git integration?
4. Which GitHub plan does the organisation have? Rulesets and environment reviewers need Team or Enterprise.
5. Is OIDC federation allowed on the existing SPs, or must we use client secrets?
6. Which two or three reports should be onboarded first?
