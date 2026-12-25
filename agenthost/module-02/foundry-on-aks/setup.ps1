#Requires -Version 7.0
<#
.SYNOPSIS
    Provision the Module 2 Foundry Hosted Agent on AKS environment.
.DESCRIPTION
    Delegates to setup.sh (via WSL on Windows) so all provisioning, validation,
    deployer RBAC assignments (including AKS RBAC Cluster Admin), shared agent
    source staging, and azd deployment logic stay identical across platforms.
    Priority: explicit argument > environment variable > built-in default.
.EXAMPLE
    .\setup.ps1
    Preview resolved configuration without calling Azure.
.EXAMPLE
    .\setup.ps1 -Apply
    Provision resources using the current Azure CLI subscription.
#>
[CmdletBinding()]
param(
    [string]$SubscriptionId = $env:AZURE_SUBSCRIPTION_ID,
    [string]$ResourceGroup = ([string]::IsNullOrWhiteSpace($env:AZURE_RESOURCE_GROUP) ? 'rg-agenthost-workshop' : $env:AZURE_RESOURCE_GROUP),
    [string]$Location = ([string]::IsNullOrWhiteSpace($env:AZURE_LOCATION) ? 'westus3' : $env:AZURE_LOCATION),
    [string]$KubernetesVersion = ([string]::IsNullOrWhiteSpace($env:KUBERNETES_VERSION) ? '1.36.3' : $env:KUBERNETES_VERSION),
    [string]$SystemNodeVmSize = ([string]::IsNullOrWhiteSpace($env:SYSTEM_NODE_VM_SIZE) ? 'Standard_D4ds_v7' : $env:SYSTEM_NODE_VM_SIZE),
    [string]$SandboxNodeVmSize = ([string]::IsNullOrWhiteSpace($env:SANDBOX_NODE_VM_SIZE) ? 'Standard_D8ds_v7' : $env:SANDBOX_NODE_VM_SIZE),
    [string]$EnvironmentName = ([string]::IsNullOrWhiteSpace($env:AZURE_ENV_NAME) ? 'foundry-on-aks' : $env:AZURE_ENV_NAME),
    [switch]$Apply
)

$ErrorActionPreference = 'Stop'

$effectiveApply = $false
if ($PSBoundParameters.ContainsKey('Apply')) {
    $effectiveApply = [bool]$Apply
} elseif (-not [string]::IsNullOrWhiteSpace($env:APPLY)) {
    switch ($env:APPLY.Trim().ToLowerInvariant()) {
        'true' { $effectiveApply = $true }
        'false' { $effectiveApply = $false }
        default { throw 'APPLY must be true or false.' }
    }
}

if ($effectiveApply -and [string]::IsNullOrWhiteSpace($SubscriptionId)) {
    $resolvedLines = if ($IsWindows) {
        & wsl.exe --exec az account show --query id --output tsv 2>$null
    } else {
        & az account show --query id --output tsv 2>$null
    }
    if ($LASTEXITCODE -eq 0 -and $resolvedLines) {
        $candidate = (@($resolvedLines) | ForEach-Object { $_.ToString().Trim() } | Where-Object { $_ } | Select-Object -Last 1)
        if (-not [string]::IsNullOrWhiteSpace($candidate)) {
            $SubscriptionId = $candidate
        }
    }
}

$argsForSetup = @(
    '--resource-group', $ResourceGroup, '--location', $Location,
    '--kubernetes-version', $KubernetesVersion,
    '--system-node-vm-size', $SystemNodeVmSize,
    '--sandbox-node-vm-size', $SandboxNodeVmSize,
    '--environment-name', $EnvironmentName
)
if (-not [string]::IsNullOrWhiteSpace($SubscriptionId)) {
    $argsForSetup += @('--subscription-id', $SubscriptionId.Trim())
}
$argsForSetup += ($effectiveApply ? '--apply' : '--no-apply')

if ($IsWindows) {
    $linuxDirectory = & wsl.exe --exec wslpath -a $PSScriptRoot
    if ($LASTEXITCODE -ne 0) { throw 'WSL cannot resolve the module path.' }
    $envArgs = @()
    foreach ($name in @('AZURE_DEPLOYER_OBJECT_ID', 'AZURE_DEPLOYER_PRINCIPAL_TYPE')) {
        $value = [Environment]::GetEnvironmentVariable($name)
        if ($value) { $envArgs += "$name=$value" }
    }
    & wsl.exe --exec env @envArgs bash "$linuxDirectory/setup.sh" @argsForSetup
} else {
    & bash (Join-Path $PSScriptRoot 'setup.sh') @argsForSetup
}
if ($LASTEXITCODE -ne 0) { throw "setup.sh failed (exit $LASTEXITCODE)." }
