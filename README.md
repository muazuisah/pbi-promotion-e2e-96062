# Power BI selective promotion: repository template

This template uses one repository for all Power BI teams. GitHub Actions promotes **only the reports and semantic models that changed** from each team's dev workspace to test (UAT) and then to prod, using [fabric-cicd](https://microsoft.github.io/fabric-cicd/).

- **[Runbook](docs/RUNBOOK.md)**: decisions, setup checklist, admin procedures and test evidence.
- **[Developer guide](docs/developer-guide.md)**: how report developers make a change.

## Layout

```
.github/            Workflows, CODEOWNERS, rulesets, PR template, Dependabot     (platform)
config/             teams.json (workspaces), governance.json (rules), parameter.yml (platform)
scripts/pbi_promote Promotion CLI used by the workflows                           (platform)
scripts/setup/      One-off setup: GitHub repo settings, OIDC federated credentials (platform)
tests/              pytest suite, run by Platform CI                              (platform)
docs/               Runbook and developer guide                                   (platform)
src/<team>/<unit>/  Power BI projects (.pbip): one report + model, or a report group (teams)
```

The units in `src/` are **samples**, and the workspace GUIDs in `config/teams.json` are placeholders. Replace both before going live. See runbook §5.

## Run locally

```powershell
python -m venv .venv
.venv\Scripts\pip install -r scripts\requirements-dev.txt
$env:PYTHONPATH = "scripts"
.venv\Scripts\python -m pytest tests -q
.venv\Scripts\python -m pbi_promote validate-repo --codeowners .github/CODEOWNERS
.venv\Scripts\python -m pbi_promote plan --units "data-visualization/*" --env test --allow-placeholder
.venv\Scripts\python -m pbi_promote deploy --env test --units-json '["data-visualization/claims-summary"]' --dry-run
```

These commands are written for PowerShell 7. In Windows PowerShell 5.1, write the JSON as `'[\"data-visualization/claims-summary\"]'`. For a real deploy from your machine, leave out `--dry-run`. It signs in with `az login` and needs real workspace GUIDs.

| Exit code | Meaning |
|---|---|
| 0 | OK |
| 1 | Validation findings or deployment failure |
| 2 | Configuration or git error |
