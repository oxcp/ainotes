#requires -Version 5.1
param(
    [switch]$MockRun,
    [switch]$Execute
)

$ErrorActionPreference = 'Stop'
$cleanupPath = Join-Path $PSScriptRoot 'cleanup.ps1'

# Run the real script in a child process with no access to the real Azure CLI.
if ($MockRun) {
    function az {
        $arguments = @($args)
        Add-Content -LiteralPath $env:CLEANUP_TEST_CALLS -Value ($arguments -join ' ')
        $state = Get-Content -Raw -LiteralPath $env:CLEANUP_TEST_STATE | ConvertFrom-Json
        $global:LASTEXITCODE = 0
        $mode = $env:CLEANUP_TEST_MODE

        function Get-Argument {
            param([string]$Flag)

            $index = [Array]::IndexOf($arguments, $Flag)
            if ($index -lt 0 -or $index + 1 -ge $arguments.Count) {
                throw "Missing stub argument: $Flag"
            }
            return $arguments[$index + 1]
        }

        $command = $arguments[0..1] -join ' '
        if ($command -eq 'account show') {
            return '{"id":"11111111-1111-1111-1111-111111111111"}'
        }
        if ((Get-Argument '--subscription') -ne '11111111-1111-1111-1111-111111111111') {
            throw 'Unexpected subscription'
        }
        switch ($command) {
            'group list' {
                $groups = @(
                    foreach ($name in $state.groups) {
                        @{ name = $name; tags = @{ deploymentSN = 'fixture' } }
                    }
                )
                return (ConvertTo-Json -InputObject $groups -Depth 5 -Compress)
            }
            'aks list' {
                if ((Get-Argument '--resource-group') -ne 'rg-agenthost-workshop') {
                    throw 'Unexpected AKS resource group'
                }
                if ($mode -eq 'malformed-inventory') {
                    return '[null]'
                }
                return (ConvertTo-Json -InputObject @($state.clusters) -Depth 5 -Compress)
            }
            'group exists' {
                if ($mode -eq 'exists-error') {
                    $global:LASTEXITCODE = 42
                    return
                }
                if ($mode -eq 'invalid-exists') {
                    return 'unknown'
                }
                return ($state.groups -contains (Get-Argument '--name')).ToString().ToLowerInvariant()
            }
            'aks delete' {
                if ((Get-Argument '--name') -ne 'aks-agenthost-fixture' -or
                    (Get-Argument '--resource-group') -ne 'rg-agenthost-workshop' -or
                    $arguments -notcontains '--yes' -or $arguments -contains '--no-wait') {
                    throw 'Unexpected AKS deletion'
                }
                if ($mode -eq 'aks-error') {
                    $global:LASTEXITCODE = 43
                    return
                }
                $state.clusters = @()
                if ($mode -eq 'auto-node') {
                    $state.groups = @($state.groups | Where-Object { $_ -ne 'custom-node-rg' })
                }
            }
            'group delete' {
                $name = Get-Argument '--name'
                if ($name -notin @('custom-node-rg', 'rg-agenthost-workshop-aks-node-fixture', 'rg-agenthost-workshop') -or
                    @($state.clusters).Count -gt 0 -or
                    $arguments -notcontains '--yes' -or $arguments -contains '--no-wait') {
                    throw 'Unexpected or out-of-order resource-group deletion'
                }
                if ($name -eq 'rg-agenthost-workshop' -and
                    @($state.groups | Where-Object { $_ -in @('custom-node-rg', 'rg-agenthost-workshop-aks-node-fixture') }).Count -gt 0) {
                    throw 'Node group must be removed before the main group'
                }
                if (($mode -eq 'node-pending' -and $name -ne 'rg-agenthost-workshop') -or
                    ($mode -eq 'main-pending' -and $name -eq 'rg-agenthost-workshop')) {
                    return
                }
                $state.groups = @($state.groups | Where-Object { $_ -ne $name })
            }
            'deployment sub' {
                if ($arguments[2] -eq 'list') {
                    $deployments = @($state.deployments | ForEach-Object { @{ name = $_ } })
                    return (ConvertTo-Json -InputObject $deployments -Compress)
                }
                if ($arguments[2] -ne 'delete' -or (Get-Argument '--name') -ne 'main-fixture' -or
                    ($state.groups -join ',') -ne 'unrelated-group') {
                    throw 'Unexpected or out-of-order subscription deployment deletion'
                }
                if ($mode -eq 'deployment-error') {
                    $global:LASTEXITCODE = 44
                    return
                }
                if ($mode -ne 'deployment-pending') {
                    $state.deployments = @($state.deployments | Where-Object { $_ -ne 'main-fixture' })
                }
            }
            default {
                throw "Unexpected Azure call: $($arguments -join ' ')"
            }
        }
        $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $env:CLEANUP_TEST_STATE
    }

    function Read-Host {
        param([string]$Prompt)

        return [string]$env:CLEANUP_TEST_CONFIRMATION
    }

    & $cleanupPath -Execute:$Execute
    exit $LASTEXITCODE
}

# Keep caller configuration intact and isolate each scenario's inventory.
$environmentNames = @(
    'RESOURCE_GROUP', 'SUBSCRIPTION_ID', 'DEPLOYMENT_SN', 'AKS_NAME', 'DEPLOYMENT_NAME',
    'CLEANUP_TEST_CALLS', 'CLEANUP_TEST_STATE', 'CLEANUP_TEST_MODE', 'CLEANUP_TEST_CONFIRMATION'
)
$originalEnvironment = @{}
$temp = Join-Path ([IO.Path]::GetTempPath()) ([Guid]::NewGuid().ToString())
$powershell = (Get-Process -Id $PID).Path
$passed = 0

function Assert-Test {
    param([bool]$Condition, [string]$Message)

    if (-not $Condition) {
        throw $Message
    }
}

try {
    foreach ($name in $environmentNames) {
        $originalEnvironment[$name] = [Environment]::GetEnvironmentVariable($name, 'Process')
        [Environment]::SetEnvironmentVariable($name, $null, 'Process')
    }
    $null = New-Item -ItemType Directory -Path $temp
    $env:CLEANUP_TEST_STATE = Join-Path $temp 'state.json'
    $env:CLEANUP_TEST_CALLS = Join-Path $temp 'calls.txt'

    $scenarios = @(
        'preview', 'ordered-cleanup', 'auto-node', 'orphan-node', 'no-aks',
        'empty-deployments', 'confirmation-space', 'confirmation-tab', 'confirmation-cr',
        'confirmation-empty', 'confirmation-wrong', 'confirmation-extra', 'confirmation-inner-space',
        'aks-error', 'exists-error', 'invalid-exists', 'node-pending', 'main-pending',
        'deployment-pending', 'retry', 'missing-suffix', 'tag-mismatch', 'unsafe-node', 'malformed-inventory'
    )
    foreach ($scenario in $scenarios) {
        $state = @{
            groups = @('rg-agenthost-workshop', 'custom-node-rg', 'unrelated-group')
            clusters = @(@{ name = 'aks-agenthost-fixture'; nodeResourceGroup = 'custom-node-rg' })
            deployments = @('main-fixture', 'unrelated-deployment')
        }
        $env:CLEANUP_TEST_MODE = $scenario
        $env:CLEANUP_TEST_CONFIRMATION = 'delete rg-agenthost-workshop'
        $env:DEPLOYMENT_SN = $null
        switch ($scenario) {
            'orphan-node' {
                $state.clusters = @()
                $state.groups[1] = 'rg-agenthost-workshop-aks-node-fixture'
            }
            'no-aks' {
                $state.clusters = @()
                $state.groups = @('rg-agenthost-workshop', 'unrelated-group')
            }
            'empty-deployments' { $state.deployments = @() }
            'confirmation-space' { $env:CLEANUP_TEST_CONFIRMATION = ' delete rg-agenthost-workshop ' }
            'confirmation-tab' { $env:CLEANUP_TEST_CONFIRMATION = "`tdelete rg-agenthost-workshop`t" }
            'confirmation-cr' { $env:CLEANUP_TEST_CONFIRMATION = "delete rg-agenthost-workshop`r" }
            'confirmation-empty' { $env:CLEANUP_TEST_CONFIRMATION = ' ' }
            'confirmation-wrong' { $env:CLEANUP_TEST_CONFIRMATION = 'delete other-group' }
            'confirmation-extra' { $env:CLEANUP_TEST_CONFIRMATION = 'delete rg-agenthost-workshop extra' }
            'confirmation-inner-space' { $env:CLEANUP_TEST_CONFIRMATION = 'delete  rg-agenthost-workshop' }
            'retry' {
                $state.groups = @('unrelated-group')
                $state.clusters = @()
                $env:DEPLOYMENT_SN = 'fixture'
            }
            'missing-suffix' {
                $state.groups = @('unrelated-group')
                $state.clusters = @()
            }
            'tag-mismatch' { $env:DEPLOYMENT_SN = 'wrong' }
            'unsafe-node' { $state.clusters[0].nodeResourceGroup = 'RG-AGENTHOST-WORKSHOP' }
        }
        $state | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $env:CLEANUP_TEST_STATE
        Set-Content -LiteralPath $env:CLEANUP_TEST_CALLS -Value ''

        $childArguments = @('-NoProfile', '-File', $PSCommandPath, '-MockRun')
        if ($scenario -ne 'preview') {
            $childArguments += '-Execute'
        }
        try {
            # Windows PowerShell wraps expected child stderr as NativeCommandError.
            $ErrorActionPreference = 'Continue'
            $output = & $powershell @childArguments 2>&1
            $code = $LASTEXITCODE
        }
        finally {
            $ErrorActionPreference = 'Stop'
        }
        $calls = Get-Content -Raw -LiteralPath $env:CLEANUP_TEST_CALLS
        $result = Get-Content -Raw -LiteralPath $env:CLEANUP_TEST_STATE | ConvertFrom-Json
        $expectedFailure = $scenario -in @(
            'confirmation-empty', 'confirmation-wrong', 'confirmation-extra', 'confirmation-inner-space',
            'aks-error', 'exists-error', 'invalid-exists', 'node-pending', 'main-pending',
            'deployment-pending', 'missing-suffix', 'tag-mismatch', 'unsafe-node', 'malformed-inventory'
        )
        Assert-Test (($code -ne 0) -eq $expectedFailure) "Unexpected exit in ${scenario}: $code`n$output"
        if ($scenario -eq 'preview' -or ($scenario -like 'confirmation-*' -and $expectedFailure) -or
            $scenario -in @('missing-suffix', 'tag-mismatch', 'unsafe-node', 'malformed-inventory')) {
            Assert-Test ($calls -notmatch '(?m)^(aks delete|group delete|deployment sub delete) ') "$scenario mutated resources"
        }
        elseif ($scenario -in @('aks-error', 'exists-error', 'invalid-exists', 'node-pending')) {
            Assert-Test ($calls -notmatch '(?m)^(group delete --name rg-agenthost-workshop |deployment sub delete )') "$scenario continued after failure"
        }
        elseif ($scenario -eq 'main-pending') {
            Assert-Test ($calls -notmatch '(?m)^deployment sub delete ') 'Deployment deleted before main group'
        }
        elseif (-not $expectedFailure) {
            Assert-Test (($result.groups -join ',') -eq 'unrelated-group') "$scenario left workshop groups"
            $expectedDeployments = if ($scenario -eq 'empty-deployments') { '' } else { 'unrelated-deployment' }
            Assert-Test (($result.deployments -join ',') -eq $expectedDeployments) "$scenario changed unrelated deployments or left workshop deployment"
        }
        if ($scenario -eq 'auto-node') {
            Assert-Test ($calls -notmatch '(?m)^group delete --name custom-node-rg ') 'Already removed node group was deleted again'
        }
        $passed++
    }
    Write-Host "PASS: $passed PowerShell cleanup offline scenarios"
}
finally {
    foreach ($name in $originalEnvironment.Keys) {
        [Environment]::SetEnvironmentVariable($name, $originalEnvironment[$name], 'Process')
    }
    foreach ($name in @('state.json', 'calls.txt')) {
        $path = Join-Path $temp $name
        if (Test-Path -LiteralPath $path) {
            Remove-Item -LiteralPath $path
        }
    }
    if (Test-Path -LiteralPath $temp) {
        Remove-Item -LiteralPath $temp
    }
}
