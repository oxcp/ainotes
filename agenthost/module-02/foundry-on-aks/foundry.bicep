targetScope = 'resourceGroup'

param location string
param accountName string
param aksId string
param hostingIdentityId string
param workloadIdentityId string
param storageAccountId string

resource account 'Microsoft.CognitiveServices/accounts@2026-07-15-preview' = {
  name: accountName
  location: location
  kind: 'AIServices'
  sku: {
    name: 'S0'
  }
  identity: {
    type: 'SystemAssigned, UserAssigned'
    userAssignedIdentities: {
      '${hostingIdentityId}': {}
    }
  }
  properties: {
    allowProjectManagement: true
    customSubDomainName: accountName
    disableLocalAuth: true
    publicNetworkAccess: 'Enabled'
    agentHostingConfigurations: [
      {
        name: 'default'
        hostingType: 'ManagedCluster'
        clusterResourceId: aksId
        hostingManagementIdentityResourceId: hostingIdentityId
        workloadIdentityResourceId: workloadIdentityId
        storageAccountResourceId: storageAccountId
      }
    ]
  }
}

output accountId string = account.id
