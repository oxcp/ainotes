targetScope = 'resourceGroup'

param aksName string
param hostingIdentityName string
param workloadIdentityName string
param storageAccountName string
param acrName string
param kubeletPrincipalId string

resource aks 'Microsoft.ContainerService/managedClusters@2024-02-01' existing = {
  name: aksName
}
resource hosting 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = {
  name: hostingIdentityName
}
resource workload 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = {
  name: workloadIdentityName
}
resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' existing = {
  name: storageAccountName
}
resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

var clusterRoles = [
  'acdd72a7-3385-48ef-bd42-f606fba81ae7' // Reader
  '85cb6faf-e071-4c9b-8136-154b5a04f717' // Kubernetes Extension Contributor
]

resource hostingClusterRoles 'Microsoft.Authorization/roleAssignments@2022-04-01' = [for roleId in clusterRoles: {
  name: guid(aks.id, hosting.id, roleId)
  scope: aks
  properties: {
    principalId: hosting.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', roleId)
  }
}]

resource federationRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(workload.id, hosting.id, 'federated-identity-contributor')
  scope: workload
  properties: {
    principalId: hosting.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7e559ce2-48d7-4b27-9128-fa1b247f1308')
  }
}

resource snapshotRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(storage.id, workload.id, 'blob-data-contributor')
  scope: storage
  properties: {
    principalId: workload.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', 'ba92f5b4-2d11-453d-a403-e96b0029c9fe')
  }
}

resource imagePullRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(acr.id, kubeletPrincipalId, 'acr-pull')
  scope: acr
  properties: {
    principalId: kubeletPrincipalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '7f951dda-4ed3-4680-a7ca-43fe172d538d')
  }
}
