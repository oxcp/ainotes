targetScope = 'resourceGroup'

param location string
param accountName string
param projectName string
param acrName string
param acrEndpoint string

@description('Model deployment name to create in Foundry')
param modelDeploymentName string = 'gpt-5.4-mini'
@description('Model version to create in Foundry')
param modelVersion string = '2026-03-17'

resource foundryAccount 'Microsoft.CognitiveServices/accounts@2025-06-01' existing = {
  name: accountName
}

resource foundryModel 'Microsoft.CognitiveServices/accounts/deployments@2026-03-01' = {
  parent: foundryAccount
  name: modelDeploymentName
  sku: {
    name: 'GlobalStandard'
    capacity: 50
  }
  properties: {
    model: {
      format: 'OpenAI'
      name: modelDeploymentName
      version: modelVersion
    }
    versionUpgradeOption: 'OnceNewDefaultVersionAvailable'
    currentCapacity: 50
    raiPolicyName: 'Microsoft.DefaultV2'
    deploymentState: 'Running'
  }
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2026-07-15-preview' = {
  parent: foundryAccount
  name: projectName
  location: location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    displayName: projectName
    description: 'Foundry project hosted on AKS'
  }
  dependsOn: [
    foundryModel
  ]
}

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

resource projectAcrPull 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  scope: acr
  name: guid(acr.id, project.id, '7f951dda-4ed3-4680-a7ca-43fe172d538d')
  properties: {
    principalId: project.identity.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d')
  }
}

resource acrConnection 'Microsoft.CognitiveServices/accounts/projects/connections@2025-04-01-preview' = {
  parent: project
  name: '${acrName}-conn'
  properties: {
    category: 'ContainerRegistry'
    target: acrEndpoint
    authType: 'ManagedIdentity'
    credentials: {
      clientId: project.identity.principalId
      resourceId: acr.id
    }
    isSharedToAll: true
    metadata: {
      ResourceId: acr.id
    }
  }
  dependsOn: [
    projectAcrPull
  ]
}

output projectId string = project.id
