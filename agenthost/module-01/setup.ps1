<#
.SYNOPSIS
    Module 1: one-step core infrastructure deployment.
.DESCRIPTION
    Thin wrapper around `az deployment sub create` for main.bicep, so the
    workshop can provision everything with a single `.\setup.ps1` call instead of
    typing the az deployment command by hand. The result is identical to running
    the Bicep deployment manually (see README Step 2).

    Optional overrides (set environment variables before running):
      RESOURCE_GROUP   default: rg-agenthost-workshop
      LOCATION         default: westus3
      DEPLOYMENT_SN    default: random 6-hex suffix (equivalent to openssl rand -hex 3)

    Any other main.bicep parameter can be overridden by appending `key=value`
    pairs as script arguments.
.EXAMPLE
    .\setup.ps1
.EXAMPLE
    .\setup.ps1 projectName=my-proj modelDeploymentName=gpt-5.4-mini
#>
[CmdletBinding()]
param(
    [Parameter(ValueFromRemainingArguments = $true)]
    [string[]]$Parameters
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Resolve the directory of this script so main.bicep is found from any cwd.
$ScriptDir = $PSScriptRoot

$ResourceGroup = if ([string]::IsNullOrEmpty($env:RESOURCE_GROUP)) { 'rg-agenthost-workshop' } else { $env:RESOURCE_GROUP }
$Location = if ([string]::IsNullOrEmpty($env:LOCATION)) { 'westus3' } else { $env:LOCATION }

# Random deployment suffix — feeds main.bicep's deploymentSN param, which
# suffixes globally-unique resource names (matches README's openssl rand -hex 3).
$DeploymentSn = $env:DEPLOYMENT_SN
if ([string]::IsNullOrEmpty($DeploymentSn)) {
    $bytes = New-Object byte[] 3
    $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try {
        $rng.GetBytes($bytes)
    }
    finally {
        $rng.Dispose()
    }
    $DeploymentSn = -join ($bytes | ForEach-Object { $_.ToString('x2') })
}

$DeploymentName = "main-$DeploymentSn"
$BicepPath = Join-Path $ScriptDir 'main.bicep'

Write-Host '==> Deploying main.bicep (single-step Bicep provisioning)'
Write-Host "    Resource Group  : $ResourceGroup"
Write-Host "    Location        : $Location"
Write-Host "    Deployment SN   : $DeploymentSn"
Write-Host "    Deployment name : $DeploymentName"
Write-Host "    Bicep path      : $BicepPath"
Write-Host ''

$deployArgs = @(
    'deployment', 'sub', 'create',
    '--name', $DeploymentName,
    '--location', $Location,
    '--template-file', $BicepPath,
    '--parameters',
    "resourceGroupName=$ResourceGroup",
    "location=$Location",
    "deploymentSN=$DeploymentSn"
)
if ($Parameters -and $Parameters.Count -gt 0) {
    $deployArgs += $Parameters
}
$deployArgs += @('--output', 'none')

& az @deployArgs
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

Write-Host ''
Write-Host "==> Deployment '$DeploymentName' complete. Outputs:"
& az deployment sub show `
    --name $DeploymentName `
    --query properties.outputs `
    --output jsonc
if ($LASTEXITCODE -ne 0) {
    exit $LASTEXITCODE
}

Write-Host 'Template deployed successfully.'
Write-Host 'Next:' -ForegroundColor Red
Write-Host '1. Verify the APIM works as standalone gateway by accessing the API through the APIM endpoint.'
Write-Host '2. Add the APIM to the Foundry project as a Foundry Native AI Gateway.'
