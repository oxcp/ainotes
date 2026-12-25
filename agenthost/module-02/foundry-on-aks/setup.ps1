#Requires -Version 7.0
[CmdletBinding()]
param(
    [string]$SubscriptionId = $env:AZURE_SUBSCRIPTION_ID,
    [string]$ResourceGroup = ($env:AZURE_RESOURCE_GROUP ? $env:AZURE_RESOURCE_GROUP : 'rg-agenthost-workshop'),
    [string]$Location = ($env:AZURE_LOCATION ? $env:AZURE_LOCATION : 'westus3'),
    [string]$KubernetesVersion = ($env:KUBERNETES_VERSION ? $env:KUBERNETES_VERSION : '1.36.3'),
    [string]$SystemNodeVmSize = ($env:SYSTEM_NODE_VM_SIZE ? $env:SYSTEM_NODE_VM_SIZE : 'Standard_D4ds_v7'),
    [string]$SandboxNodeVmSize = ($env:SANDBOX_NODE_VM_SIZE ? $env:SANDBOX_NODE_VM_SIZE : 'Standard_D8ds_v7'),
    [string]$EnvironmentName = ($env:AZURE_ENV_NAME ? $env:AZURE_ENV_NAME : 'foundry-on-aks'),
    [switch]$Apply = ($env:APPLY ? [bool]::Parse($env:APPLY) : $false)
)

$ErrorActionPreference = 'Stop'
if ($Apply -and [string]::IsNullOrWhiteSpace($SubscriptionId)) {
    $resolvedSubscription = if ($IsWindows) {
        & wsl.exe --exec az account show --query id --output tsv 2>$null
    } else {
        & az account show --query id --output tsv 2>$null
    }
    if ($LASTEXITCODE -eq 0 -and -not [string]::IsNullOrWhiteSpace($resolvedSubscription)) {
        $SubscriptionId = $resolvedSubscription.Trim()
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
$argsForSetup += ($Apply ? '--apply' : '--no-apply')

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
