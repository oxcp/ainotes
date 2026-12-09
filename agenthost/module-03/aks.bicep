// aks.bicep — Module 3 (Solution B): AKS + agent-sandbox, reusing Module 1 resources
//
// Provisions an AKS cluster INTO the Module 1 resource group and wires it to the
// resources Module 1 already created (referenced as `existing`, never recreated):
//   - Azure Container Registry  : acragenthost<SN>      (image pull)
//   - User-Assigned Managed Id  : id-agenthost-<SN>     (workload identity federation)
//   - Azure Blob Storage        : stcagenthost<SN>      (cold state, container agent-state)
//   - Shared VNet               : sboxvnet-<SN>/aks-subnet (Module 1 Blob Private Link/DNS)
//   (APIM is consumed at runtime via Kubernetes secrets created by prepare-agent-sandbox.sh.)
//
// Creates: a control-plane UAMI with VNet Network Contributor before the
// baseline AKS cluster (OIDC + Workload Identity + Blob CSI driver),
// AcrPull and Storage Blob Data Contributor for the kubelet identity, Storage
// Blob Data Contributor for direct Blob SDK access by the application UAMI, and
// a federated identity credential on that UAMI trusting the AKS OIDC issuer for
// system:serviceaccount:<ns>:<sa>.
//
// The AKS Pod Sandboxing node pool is added by prepare-agent-sandbox.sh using `az aks nodepool add`
// with `--os-sku AzureLinux --workload-runtime KataVmIsolation`, because the ARM/Bicep
// schema lags behind the CLI surface for that runtime value.

targetScope = 'resourceGroup'

@description('Azure region for the AKS cluster + its node resource group. Defaults to westus3 to match Module 1. The AKS resource is still created INTO the Module 1 resource group.')
param location string = 'westus3'

@description('Deployment suffix from Module 1 (resource-group tag deploymentSN)')
param deploymentSN string

@description('Existing ACR name from Module 1 (e.g. acragenthost<SN>)')
param acrName string

@description('Existing User-Assigned Managed Identity name from Module 1 (e.g. id-agenthost-<SN>)')
param identityName string

@description('Existing Storage account name from Module 1 (e.g. stcagenthost<SN>)')
param storageAccountName string

@description('AKS cluster name passed by prepare-agent-sandbox.sh (e.g. aks-agenthost-<SN>)')
param aksName string

@description('Kubernetes namespace the agent workload runs in')
param namespace string = 'agent'

@description('Kubernetes service account federated with the Module 1 UAMI')
param serviceAccountName string = 'agent-sa'

@description('Kubernetes version. Leave EMPTY to use the AKS-recommended default (safest). Pinning a minor that is not GA in the target region makes control-plane provisioning fail — the node resource group is created but stays empty.')
param kubernetesVersion string = ''

@description('System node pool VM size')
//param systemNodeVmSize string = 'Standard_D4as_v5'
param systemNodeVmSize string = 'standard_d4ds_v7'

@description('System node pool OS SKU. Only the sandbox (kata) node pool needs Azure Linux; the system pool can remain Ubuntu.')
param systemNodeOsSku string = 'Ubuntu'

// var storageBlobDataContributorRoleId = 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'

resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' existing = {
  name: acrName
}

resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' existing = {
  name: identityName
}

resource storage 'Microsoft.Storage/storageAccounts@2023-01-01' existing = {
  name: storageAccountName
}

resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' existing = {
  name: 'sboxvnet-${deploymentSN}'
}

resource clusterIdentity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: '${aksName}-control-plane'
  location: location
}

resource networkRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(vnet.id, clusterIdentity.id, 'network-contributor')
  scope: vnet
  properties: {
    principalId: clusterIdentity.properties.principalId
    principalType: 'ServicePrincipal'
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', '4d97b98b-1d4f-4787-a291-c67834d212e7')
  }
}

resource aks 'Microsoft.ContainerService/managedClusters@2024-02-01' = {
  name: aksName
  location: location
  identity: {
    type: 'UserAssigned'
    userAssignedIdentities: {
      '${clusterIdentity.id}': {}
    }
  }
  tags: {
    module: 'module-03'
    solution: 'aks-agent-sandbox'
    deploymentSN: deploymentSN
  }
  properties: {
    kubernetesVersion: empty(kubernetesVersion) ? null : kubernetesVersion
    // Node infrastructure is separate from the workshop's shared VNet.
    nodeResourceGroup: '${resourceGroup().name}-aks-node-${deploymentSN}'
    dnsPrefix: aksName
    enableRBAC: true
    oidcIssuerProfile: {
      enabled: true
    }
    securityProfile: {
      workloadIdentity: {
        enabled: true
      }
    }
    storageProfile: {
      blobCSIDriver: {
        enabled: true
      }
    }
    agentPoolProfiles: [
      {
        name: 'system'
        count: 1
        minCount: 1
        maxCount: 3
        vmSize: systemNodeVmSize
        osType: 'Linux'
        osSKU: systemNodeOsSku
        mode: 'System'
        type: 'VirtualMachineScaleSets'
        enableAutoScaling: true
        nodeTaints: []
        vnetSubnetID: '${vnet.id}/subnets/aks-subnet'
      }
    ]
    networkProfile: {
      networkPlugin: 'azure'
      networkPluginMode: 'overlay'
      networkPolicy: 'azure'
      podCidr: '10.42.0.0/16'
      serviceCidr: '10.41.0.0/16'
      dnsServiceIP: '10.41.0.10'
      loadBalancerSku: 'standard'
    }
  }
  dependsOn: [
    networkRole
  ]
}

// Blob CSI mounts are performed by the node-side driver before the application
// starts, so storage access belongs to the AKS kubelet identity rather than the
// pod's federated Workload Identity. The nested deployment can safely key each
// role-assignment name by the runtime principal, including after AKS recreation.
module kubeletRbac 'aks-kubelet-rbac.bicep' = {
  name: 'kubelet-rbac-${deploymentSN}'
  params: {
    acrName: acrName
    storageAccountName: storageAccountName
    kubeletPrincipalId: aks.properties.identityProfile.kubeletidentity.objectId
  }
}

// Retain application-level Blob access for workloads that use the Blob SDK
// directly through the federated Workload Identity instead of the CSI volume.
// resource storageBlobAppRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
//   name: guid(storage.id, identity.id, storageBlobDataContributorRoleId)
//   scope: storage
//   properties: {
//     roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', storageBlobDataContributorRoleId)
//     principalId: identity.properties.principalId
//     principalType: 'ServicePrincipal'
//   }
// }

resource federatedCredential 'Microsoft.ManagedIdentity/userAssignedIdentities/federatedIdentityCredentials@2023-01-31' = {
  parent: identity
  name: 'aks-agenthost-${deploymentSN}-fed'
  properties: {
    issuer: aks.properties.oidcIssuerProfile.issuerURL
    subject: 'system:serviceaccount:${namespace}:${serviceAccountName}'
    audiences: [
      'api://AzureADTokenExchange'
    ]
  }
}

output aksName string = aks.name
output aksFqdn string = aks.properties.fqdn
output aksNodeResourceGroup string = aks.properties.nodeResourceGroup
output aksOidcIssuerUrl string = aks.properties.oidcIssuerProfile.issuerURL
output kubeletIdentityClientId string = aks.properties.identityProfile.kubeletidentity.clientId
output identityClientId string = identity.properties.clientId
output acrLoginServer string = acr.properties.loginServer
output namespace string = namespace
output serviceAccountName string = serviceAccountName
