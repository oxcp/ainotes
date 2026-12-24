targetScope = 'resourceGroup'

param location string = 'westus3'
param deploymentSN string

var prefix = 'foundry-aks'

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: 'sboxvnet-${deploymentSN}'
}

resource aksSubnet 'Microsoft.Network/virtualNetworks/subnets@2024-05-01' existing = {
  parent: vnet
  name: 'foundry-aks-subnet'
}

resource clusterIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = {
  name: 'id-agenthost-${deploymentSN}'
}

resource hostingIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-${prefix}-hosting-${deploymentSN}'
  location: location
}

resource workloadIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: 'id-${prefix}-snapshots-${deploymentSN}'
  location: location
}

resource networkRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(aksSubnet.id, clusterIdentity.id, 'network-contributor')
  scope: aksSubnet
  properties: {
    principalId: clusterIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4d97b98b-1d4f-4787-a291-c67834d212e7')
  }
}

resource storage 'Microsoft.Storage/storageAccounts@2023-05-01' = {
  // Azure Storage account names allow lowercase alphanumeric characters only (no hyphens).
  name: 'stfaks${deploymentSN}'
  location: location
  kind: 'StorageV2'
  sku: {
    name: 'Standard_LRS'
  }
  properties: {
    accessTier: 'Hot'
    supportsHttpsTrafficOnly: true
    minimumTlsVersion: 'TLS1_2'
    allowSharedKeyAccess: false
    allowBlobPublicAccess: false
    isHnsEnabled: false
    publicNetworkAccess: 'Disabled'
    networkAcls: {
      defaultAction: 'Deny'
      bypass: 'None'
    }
  }
}

resource blobDns 'Microsoft.Network/privateDnsZones@2024-06-01' existing = {
  name: 'privatelink.blob.${environment().suffixes.storage}'
}

resource blobEndpoint 'Microsoft.Network/privateEndpoints@2024-05-01' = {
  name: 'pe-${storage.name}-blob'
  location: location
  properties: {
    subnet: {
      id: '${vnet.id}/subnets/private-link-subnet'
    }
    privateLinkServiceConnections: [
      {
        name: 'snapshots'
        properties: {
          privateLinkServiceId: storage.id
          groupIds: [
            'blob'
          ]
        }
      }
    ]
  }
}

resource blobZoneGroup 'Microsoft.Network/privateEndpoints/privateDnsZoneGroups@2024-05-01' = {
  parent: blobEndpoint
  name: 'default'
  properties: {
    privateDnsZoneConfigs: [
      {
        name: 'blob'
        properties: {
          privateDnsZoneId: blobDns.id
        }
      }
    ]
  }
}

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: 'acragenthost${deploymentSN}'
}

output aksName string = 'aks-${prefix}-${deploymentSN}'
output aksSubnetId string = aksSubnet.id
output clusterIdentityId string = clusterIdentity.id
output hostingIdentityId string = hostingIdentity.id
output workloadIdentityId string = workloadIdentity.id
output storageAccountId string = storage.id
output acrId string = acr.id
output acrEndpoint string = acr.properties.loginServer
