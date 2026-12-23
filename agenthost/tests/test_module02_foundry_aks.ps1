#Requires -Version 7.0
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$scriptPath = Join-Path $PSScriptRoot '..\module-02-foundry-on-aks\setup.ps1'
$global:foundryTestCalls = [System.Collections.Generic.List[object]]::new()
$global:foundryTestScenario = ''

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) {
        throw $Message
    }
}

function global:az {
    $global:foundryTestCalls.Add(@('az') + $args)
    $global:LASTEXITCODE = 0
    $command = $args -join ' '
    $scope = '/subscriptions/test-sub/resourceGroups/rg-foundry-on-aks/providers'

    switch -Wildcard ($command) {
        'account set *' { return }
        'provider register *' { return }
        'group create *' { return }
        'deployment group create *--name foundry-aks-resources *' {
            $values = @{
                aksName = 'aks-test'
                aksSubnetId = "$scope/Microsoft.Network/virtualNetworks/vnet-test/subnets/aks"
                clusterIdentityId = "$scope/Microsoft.ManagedIdentity/userAssignedIdentities/cluster-test"
                hostingIdentityId = "$scope/Microsoft.ManagedIdentity/userAssignedIdentities/hosting-test"
                workloadIdentityId = "$scope/Microsoft.ManagedIdentity/userAssignedIdentities/workload-test"
                storageAccountId = "$scope/Microsoft.Storage/storageAccounts/sttest"
                acrId = "$scope/Microsoft.ContainerRegistry/registries/acrtest"
                acrEndpoint = 'acrtest.azurecr.io'
            }
            $outputs = @{}
            foreach ($key in $values.Keys) {
                $outputs[$key] = @{ value = $values[$key] }
            }
            return @{ properties = @{ outputs = $outputs } } | ConvertTo-Json -Depth 6
        }
        'aks list *' {
            if ($global:foundryTestScenario -eq 'rerun') {
                return '[{"name":"aks-test"}]'
            }
            return '[]'
        }
        'aks create *' {
            if ($global:foundryTestScenario -eq 'cli-failure') {
                $global:LASTEXITCODE = 17
            }
            return
        }
        'aks nodepool list *' {
            if ($global:foundryTestScenario -eq 'rerun') {
                return '[{"name":"system"},{"name":"sandbox"}]'
            }
            return '[{"name":"system"}]'
        }
        'aks nodepool add *' { return }
        'aks show *' {
            return @{
                id = "$scope/Microsoft.ContainerService/managedClusters/aks-test"
                provisioningState = 'Succeeded'
                location = 'westus2'
                networkProfile = @{ networkPlugin = 'azure'; networkPluginMode = 'overlay'; networkPolicy = 'azure' }
                oidcIssuerProfile = @{ enabled = $true }
                securityProfile = @{ workloadIdentity = @{ enabled = $true } }
                aadProfile = @{ enableAzureRbac = $true }
                identityProfile = @{ kubeletidentity = @{ objectId = 'kubelet-principal' } }
            } | ConvertTo-Json -Depth 6
        }
        'aks nodepool show *' {
            $image = if ($global:foundryTestScenario -eq 'old-image') {
                'AKSAzureLinux-V3katagen2-202608.13.0'
            }
            else {
                'AKSAzureLinux-V3katagen2-202608.14.0'
            }
            $runtime = if ($global:foundryTestScenario -eq 'wrong-runtime') { 'runc' } else { 'KataVmIsolation' }
            return @{
                provisioningState = 'Succeeded'
                mode = 'User'
                osSku = 'AzureLinux'
                workloadRuntime = $runtime
                count = 1
                nodeLabels = @{ 'agents.ai.azure.com/sandbox-node' = 'true' }
                nodeImageVersion = $image
            } | ConvertTo-Json -Depth 4
        }
        'deployment group create *--name foundry-aks-permissions *' { return }
        default { throw "Unexpected az command: $command" }
    }
}

function global:azd {
    $global:foundryTestCalls.Add(@('azd') + $args)
    $global:LASTEXITCODE = 0
    switch ($args[0]) {
        'env' {
            if ($args[1] -eq 'list') {
                if ($global:foundryTestScenario -eq 'rerun') {
                    return '[{"Name":"foundry-on-aks"}]'
                }
                return '[]'
            }
            if ($args[1] -eq 'set') {
                Assert-True ($args.Count -eq 4) 'azd env set must receive exactly one name and one value.'
            }
        }
        'provision' {
            Assert-True ($env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS -eq 'true') 'Missing process-level AKS preview flag.'
            Assert-True ($env:AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE -eq 'true') 'Missing process-level ACR reuse flag.'
            if ($global:foundryTestScenario -eq 'azd-failure') {
                $global:LASTEXITCODE = 19
            }
        }
        'show' { return }
        default { throw "Unexpected azd command: $args" }
    }
}

$originalAksFlag = $env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS
$originalAcrFlag = $env:AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE
$configurationNames = @(
    'AZURE_SUBSCRIPTION_ID', 'AZURE_RESOURCE_GROUP', 'AZURE_LOCATION',
    'KUBERNETES_VERSION', 'SYSTEM_NODE_VM_SIZE', 'SANDBOX_NODE_VM_SIZE',
    'AZURE_ENV_NAME', 'APPLY'
)
$originalConfiguration = @{}
foreach ($name in $configurationNames) {
    $originalConfiguration[$name] = [Environment]::GetEnvironmentVariable($name)
    [Environment]::SetEnvironmentVariable($name, $null)
}
try {
    & $scriptPath
    Assert-True ($global:foundryTestCalls.Count -eq 0) 'Preview must not call Azure.'

    $environmentValues = @('env-sub', 'env-rg', 'eastus', '1.37.1', 'system-env', 'sandbox-env', 'env-name', 'true')
    for ($index = 0; $index -lt $configurationNames.Count; $index++) {
        [Environment]::SetEnvironmentVariable($configurationNames[$index], $environmentValues[$index])
    }
    $preview = & $scriptPath -Apply:$false 6>&1 | Out-String
    foreach ($value in $environmentValues[0..6]) {
        Assert-True ($preview.Contains($value)) "Preview must read environment value $value."
    }
    Assert-True ($global:foundryTestCalls.Count -eq 0) 'Explicit false must override APPLY=true.'
    $preview = & $scriptPath -Apply:$false -SubscriptionId arg-sub -ResourceGroup arg-rg `
        -Location westus3 -KubernetesVersion 1.38.1 -SystemNodeVmSize system-arg `
        -SandboxNodeVmSize sandbox-arg -EnvironmentName arg-name 6>&1 | Out-String
    foreach ($value in @('arg-sub', 'arg-rg', 'westus3', '1.38.1', 'system-arg', 'sandbox-arg', 'arg-name')) {
        Assert-True ($preview.Contains($value)) "Explicit parameter must override the environment: $value."
    }
    foreach ($name in $configurationNames) {
        [Environment]::SetEnvironmentVariable($name, $null)
    }
    $env:APPLY = 'not-a-boolean'
    $failure = $null
    try {
        & $scriptPath
    }
    catch {
        $failure = $_
    }
    Assert-True ($null -ne $failure) 'Invalid APPLY must fail rather than enable deployment.'
    Assert-True ($global:foundryTestCalls.Count -eq 0) 'Invalid APPLY must fail before Azure calls.'
    & $scriptPath -Apply:$false
    Remove-Item Env:\APPLY
    Write-Host 'PASS: environment values and explicit parameter precedence'

    foreach ($scenario in @('new', 'rerun', 'old-image', 'wrong-runtime', 'cli-failure', 'azd-failure')) {
        $global:foundryTestCalls.Clear()
        $global:foundryTestScenario = $scenario
        $env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = 'previous-aks'
        $env:AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE = 'previous-acr'
        $failure = $null
        try {
            & $scriptPath -Apply -SubscriptionId 'test-sub'
        }
        catch {
            $failure = $_
        }
        $calls = @($global:foundryTestCalls | ForEach-Object { $_ -join ' ' })
        if ($scenario -in @('new', 'rerun')) {
            Assert-True ($null -eq $failure) "Scenario $scenario failed: $failure"
            Assert-True ($calls -contains 'azd provision --no-prompt') 'Foundry must be provisioned.'
            Assert-True ($calls -contains 'azd env set AZURE_RESOURCE_GROUP rg-foundry-on-aks') 'Resource group must propagate to azd.'
            Assert-True ($calls -contains 'azd env set AZURE_CONTAINER_REGISTRY_ENDPOINT acrtest.azurecr.io') 'Use the module ACR.'
            Assert-True ([bool]($calls -match 'azd env set STORAGE_ACCOUNT_RESOURCE_ID .*/sttest$')) 'Snapshot storage ID must reach azd.'
            Assert-True ([bool]($calls -match 'azd env set HOSTING_IDENTITY_RESOURCE_ID .*/hosting-test$')) 'Hosting identity must reach azd.'
            Assert-True ([bool]($calls -match 'azd env set WORKLOAD_IDENTITY_RESOURCE_ID .*/workload-test$')) 'Snapshot identity must reach azd.'
            $permissionsIndex = [array]::FindIndex($calls, [Predicate[string]] { param($call) $call -like '*--name foundry-aks-permissions *' })
            $provisionIndex = [array]::IndexOf($calls, 'azd provision --no-prompt')
            Assert-True ($permissionsIndex -ge 0 -and $permissionsIndex -lt $provisionIndex) 'RBAC must precede Foundry provisioning.'
            if ($scenario -eq 'new') {
                Assert-True ([bool]($calls -match '^az aks create .*--vnet-subnet-id .*/subnets/aks ')) 'Cluster must use its new VNet subnet.'
                Assert-True ([bool]($calls -match '^az aks nodepool add .*--workload-runtime KataVmIsolation .*agents.ai.azure.com/sandbox-node=true')) 'Create the labelled Kata pool.'
                Assert-True ([bool]($calls -match '^azd env new ')) 'Create a new azd environment.'
            }
            else {
                Assert-True (-not [bool]($calls -match '^az aks (create|nodepool add) ')) 'Reruns must not recreate AKS or the sandbox pool.'
                Assert-True ($calls -contains 'azd env select foundry-on-aks') 'Select the existing environment.'
            }
        }
        else {
            Assert-True ($null -ne $failure) "Scenario $scenario should fail."
            $expectedError = switch ($scenario) {
                'old-image' { 'Sandbox node image must be' }
                'wrong-runtime' { 'Sandbox pool does not meet' }
                'cli-failure' { 'exit 17' }
                'azd-failure' { 'exit 19' }
            }
            Assert-True ($failure.Exception.Message.Contains($expectedError)) "Wrong failure for ${scenario}: $failure"
            if ($scenario -ne 'azd-failure') {
                Assert-True (-not [bool]($calls -match '^azd ')) 'Invalid cluster or CLI failure must stop before azd.'
            }
            else {
                Assert-True ($calls -notcontains 'azd show') 'Failed provision must not report success.'
            }
        }
        Assert-True ($env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS -eq 'previous-aks') 'Restore the AKS flag, including on failure.'
        Assert-True ($env:AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE -eq 'previous-acr') 'Restore the ACR flag, including on failure.'
        Write-Host "PASS: $scenario"
    }

    $global:foundryTestCalls.Clear()
    $global:foundryTestScenario = 'new'
    $env:AZURE_SUBSCRIPTION_ID = 'environment-sub'
    $env:APPLY = 'true'
    & $scriptPath
    $calls = @($global:foundryTestCalls | ForEach-Object { $_ -join ' ' })
    Assert-True ($calls -contains 'az account set --subscription environment-sub') 'Subscription must come from the environment.'
    Assert-True ($calls -contains 'azd provision --no-prompt') 'APPLY=true must enable deployment.'
    $env:APPLY = 'false'
    $global:foundryTestCalls.Clear()
    & $scriptPath -Apply -SubscriptionId explicit-sub
    $calls = @($global:foundryTestCalls | ForEach-Object { $_ -join ' ' })
    Assert-True ($calls -contains 'az account set --subscription explicit-sub') 'Explicit subscription must override the environment.'
    Assert-True ($calls -contains 'azd provision --no-prompt') 'Explicit Apply must override APPLY=false.'
    Write-Host 'PASS: environment-only apply and explicit apply override'
}
finally {
    foreach ($name in $configurationNames) {
        [Environment]::SetEnvironmentVariable($name, $originalConfiguration[$name])
    }
    $env:AZD_ALPHA_ENABLE_AGENTS_BYO_AKS = $originalAksFlag
    $env:AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE = $originalAcrFlag
    Remove-Item Function:\az, Function:\azd
    Remove-Variable foundryTestCalls, foundryTestScenario -Scope Global
}
$global:LASTEXITCODE = 0
