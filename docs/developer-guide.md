# Developer guide: changing a Power BI report

Follow these steps for every change to a report or semantic model. You only work inside your team's folder, `src/<your-team>/`. Everything else is managed by the platform team.

## One-time setup

1. Install [Git](https://git-scm.com/download/win) and [Power BI Desktop](https://aka.ms/pbidesktopstore). Optionally install GitHub Desktop or VS Code.
2. In Power BI Desktop, turn on **File → Options → Preview features → Power BI Project (.pbip) save option** and **Store reports using enhanced metadata format (PBIR)**.
3. Clone the repository. On Windows, enable long paths first, because report folders can be deep:
   ```powershell
   git config --global core.longpaths true
   git clone https://github.com/<org>/<repo>.git
   ```

## Every change

1. **Get the work item:** a STRY, RITM or INC number, for example `STRY0012345`.
2. **Create a branch from up-to-date `main`.** The name must be the ID, optionally followed by a short lowercase description:
   ```powershell
   git switch main
   git pull
   git switch -c STRY0012345-claims-trend
   ```
   Valid: `STRY0012345`, `RITM0004567-new-kpi`, `INC0001234-fix-filter`. Invalid: `feature/claims`, `STRY12345`, `STRY0012345_Claims`.
3. **Edit in Power BI Desktop.** Open the `.pbip` file in your unit folder, for example `src/data-visualization/claims-summary/Claims Summary.pbip`, then save.
   - For a **new report**, create a new unit folder using lowercase letters and hyphens, such as `src/<team>/my-new-report/`. Use **Save as → Power BI project** to save the report there. Its semantic model must be in the same folder.
   - Never commit `.pbix` files. `.gitignore` excludes the local cache and settings files.
4. **Test in your team's dev workspace.** Publish from Desktop, or let the pipeline do it if your platform team has turned on automatic dev deploys.
5. **Commit and push:**
   ```powershell
   git add src/data-visualization/claims-summary
   git commit -m "STRY0012345: Add claims trend page"
   git push -u origin STRY0012345-claims-trend
   ```
6. **Open a pull request to `main`.** The title must start with the same ID, for example `STRY0012345: Add claims trend page`. Fill in the template.
7. **Fix any validation errors.** The **Validate pull request** check lists each problem and the file it concerns. The common ones are:

   | Message | Fix |
   |---|---|
   | Branch name does not match | Create a correctly named branch, push to it, and open a new PR. A branch cannot be renamed into a valid name for an existing PR. |
   | Title must start with the work item ID | Edit the PR title. The check re-runs automatically. |
   | Changes more than one team | Split the PR, one per team. |
   | Points to a semantic model outside this unit | Move the report and its model into the same unit folder. |
   | File must not be committed | Remove `.pbix`, `.abf` or `localSettings.json` files from the PR. |
   | Name also exists in another unit | Items of the same type in one team must have unique names. Rename one of them. |

8. **Review and merge.** Your team's reviewer approves and merges (squash). The change then goes to **test (UAT)** automatically. It reaches **prod** after the release approvers approve the deployment on the **Actions** tab.

## Tips

- Keep a PR to a single work item and, ideally, to a single unit. Smaller PRs are reviewed and promoted faster.
- If `main` has moved on, update your branch (**Update branch** button, or `git merge origin/main`) before merging.
- Do not edit files outside `src/<your-team>/`. For a change to pipelines or settings, ask the platform team.
- If Windows blocks a downloaded script, run `Unblock-File <path>`.
