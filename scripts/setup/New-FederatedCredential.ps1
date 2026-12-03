<#
.SYNOPSIS
    Lets a GitHub environment sign in as an existing service principal with OIDC (no client secret).

.DESCRIPTION
    Adds a federated identity credential to the Entra ID app registration of the service principal
    used for one environment. The subject is repo:<org>/<repo>:environment:<env>, so only jobs that
    run in that GitHub environment (and pass its protection rules) can get a token.

    Some repositories issue OIDC tokens with immutable subjects that include the owner and repository
    IDs: repo:<org>@<org-id>/<repo>@<repo-id>:environment:<env>. If azure/login fails with AADSTS700213
    ("No matching federated identity record found"), the error shows the subject GitHub sent. Rerun
    with -ImmutableSubject (needs the GitHub CLI) or pass that exact value with -Subject.

    Idempotent: an existing credential with the same subject is left unchanged.
    Requires the Azure CLI, signed in as an owner of the app registration (or Application Administrator).

.EXAMPLE
    ./scripts/setup/New-FederatedCredential.ps1 -Repository abcbs/powerbi-reports -Environment prod -ClientId <prod-sp-app-id>

.EXAMPLE
    ./scripts/setup/New-FederatedCredential.ps1 -Repository abcbs/powerbi-reports -Environment prod -ClientId <prod-sp-app-id> -ImmutableSubject
#>
[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory)]
    [ValidatePattern('^[\w.-]+/[\w.-]+$')]
    [string]$Repository,

    [Parameter(Mandatory)]
    [ValidateSet('dev', 'test', 'prod')]
    [string]$Environment,

    # Application (client) ID of the service principal for this environment.
    [Parameter(Mandatory)]
    [ValidatePattern('^[0-9a-fA-F-]{36}$')]
    [string]$ClientId,

    [string]$Issuer = 'https://token.actions.githubusercontent.com',

    # Use the immutable subject format repo:<org>@<org-id>/<repo>@<repo-id>:environment:<env>.
    [switch]$ImmutableSubject,

    # Exact subject to trust (overrides the computed one), e.g. copied from an AADSTS700213 error.
    [string]$Subject
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

if (-not (Get-Command az -ErrorAction SilentlyContinue)) { throw 'The Azure CLI (az) is required.' }

if ($Subject) {
    $subject = $Subject
} elseif ($ImmutableSubject) {
    if (-not (Get-Command gh -ErrorAction SilentlyContinue)) { throw '-ImmutableSubject needs the GitHub CLI (gh).' }
    $json = gh api "repos/$Repository"
    if ($LASTEXITCODE -ne 0 -or -not $json) { throw "Could not read repository $Repository with gh." }
    $repo = ($json -join "`n") | ConvertFrom-Json
    $subject = "repo:$($repo.owner.login)@$($repo.owner.id)/$($repo.name)@$($repo.id):environment:$Environment"
} else {
    $subject = "repo:${Repository}:environment:$Environment"
}
$name = ("github-" + ($Repository -replace '[^A-Za-z0-9-]', '-') + "-$Environment").ToLowerInvariant()
if ($name.Length -gt 110) { $name = $name.Substring(0, 110) }

$credentials = az ad app federated-credential list --id $ClientId -o json
if ($LASTEXITCODE -ne 0) { throw "Could not read the app registration $ClientId. Check that you are signed in (az login) and own the app." }
$credentials = @(($credentials -join "`n") | ConvertFrom-Json | ForEach-Object { $_ })
$existing = @($credentials | Where-Object { $_.subject -eq $subject })
if ($existing.Count -gt 0) {
    Write-Host "Federated credential '$($existing[0].name)' already trusts $subject."
    return
}
# Names must be unique per app; a credential for the other subject format may already use the base name.
$baseName = $name
$suffix = 2
while (@($credentials | Where-Object { $_.name -eq $name }).Count -gt 0) {
    $name = "$baseName-$suffix"
    $suffix++
}

$definition = @{
    name        = $name
    issuer      = $Issuer
    subject     = $subject
    description = "GitHub Actions deployments from $Repository to the $Environment environment"
    audiences   = @('api://AzureADTokenExchange')
} | ConvertTo-Json

if ($PSCmdlet.ShouldProcess($ClientId, "Add federated credential for $subject")) {
    $file = New-TemporaryFile
    try {
        [IO.File]::WriteAllText($file, $definition)
        az ad app federated-credential create --id $ClientId --parameters "@$file" -o none
        if ($LASTEXITCODE -ne 0) { throw 'az ad app federated-credential create failed.' }
    } finally {
        Remove-Item $file -Force
    }
    Write-Host "Added federated credential '$name' ($subject) to app $ClientId."
}
