// core.bicep — Module 1: Shared resource deployments within the resource group
// Called as a module from main.bicep (targetScope = resourceGroup).

targetScope = 'resourceGroup'

param location string
param vnetName string
param storageAccountName string
param apimName string
param apimPublisherEmail string
param apimPublisherName string
param identityName string
param keyVaultName string
param acrName string
param tenantId string

@description('Audience (App ID URI / client ID) expected in the caller JWT by the APIM AI gateway')
param apimAudience string

@description('Foundry (AIServices) resource name, already suffixed by main.bicep')
param foundryResourceName string

@description('Foundry project name')
param projectName string

@description('Default azd environment tag applied to the Foundry account')
param azdEnvName string

@description('Model deployment name to create in Foundry')
param modelDeploymentName string

@description('Model version to deploy')
param modelVersion string

// Cognitive Services OpenAI User — lets APIM's managed identity call Foundry
// inference when the account has disableLocalAuth = true (keys disabled).
// Includes the data action Microsoft.CognitiveServices/accounts/OpenAI/responses/*.
var openAiUserRoleId = '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd'

// Azure AI User (formerly "Azure AI User", now "Foundry User") — grants
// Microsoft.CognitiveServices/* data actions so the UAMI can call the Foundry
// Responses API via the https://ai.azure.com audience.
var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'

// Storage Blob Data Contributor — lets the UAMI read/write agent state blobs
// (the container app / sandbox / pod persists conversation state as JSON blobs).
var storageBlobDataContributorRoleId = 'ba92f5b4-2d11-453d-a403-e96b0029c9fe'
var gatewayApiPath = 'foundry'
var entraLoginEndpoint = environment().authentication.loginEndpoint

// APIM validates the caller's Entra ID token, then replaces backend auth with
// the APIM user-assigned managed identity when forwarding to Foundry.
var gatewayPolicyTemplate = '''
<policies>
  <inbound>
    <base />
    <validate-jwt header-name="Authorization" failed-validation-httpcode="401" failed-validation-error-message="Unauthorized: invalid or missing token">
      <openid-config url="__LOGIN_ENDPOINT____TENANT_ID__/v2.0/.well-known/openid-configuration" />

      <issuers>
        <issuer>https://sts.windows.net/__TENANT_ID__/</issuer>
        <issuer>__LOGIN_ENDPOINT____TENANT_ID__/v2.0</issuer>
      </issuers>
    </validate-jwt>
    <set-backend-service backend-id="foundry-backend" />
    <authentication-managed-identity resource="https://ai.azure.com" />
  </inbound>
  <backend>
    <base />
  </backend>
  <outbound>
    <base />
  </outbound>
  <on-error>
    <base />
  </on-error>
</policies>
'''

// ── User-Assigned Managed Identity ──────────────────────────────────────────
resource identity 'Microsoft.ManagedIdentity/userAssignedIdentities@2023-01-31' = {
  name: identityName
  location: location
}

// ── Azure Blob Storage (Cool tier, versioning enabled) ───────────────────────
resource storage 'Microsoft.Storage/storageAccounts@2023-01-01' = {
  name: storageAccountName
  location: location
  sku: {
    name: 'Standard_LRS'
  }
  kind: 'StorageV2'
  properties: {
    accessTier: 'Cool'
    allowBlobPublicAccess: false
    minimumTlsVersion: 'TLS1_2'
    supportsHttpsTrafficOnly: true
  }
}

resource blobService 'Microsoft.Storage/storageAccounts/blobServices@2023-01-01' = {
  parent: storage
  name: 'default'
  properties: {
    isVersioningEnabled: true
  }
}

resource stateContainer 'Microsoft.Storage/storageAccounts/blobServices/containers@2023-01-01' = {
  parent: blobService
  name: 'agent-state'
  properties: {
    publicAccess: 'None'
  }
}

// NSG for aks-subnet allowing inbound HTTP (TCP 80) for Module 3 LoadBalancer services.
resource aksSubnetNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: '${vnetName}-aks-nsg'
  location: location
  properties: {
    securityRules: [
      {
        name: 'AllowHttpInbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '80'
          sourceAddressPrefix: '*'
          destinationAddressPrefix: '*'
        }
      }
    ]
  }
}

// NSG for foundry-aks-subnet allowing inbound HTTP (TCP 80) and HTTPS (TCP 443) for Module 2 BYO-AKS.
resource foundryAksSubnetNsg 'Microsoft.Network/networkSecurityGroups@2024-05-01' = {
  name: '${vnetName}-foundry-aks-nsg'
  location: location
  properties: {
    securityRules: [
      {
        name: 'AllowHttpInbound'
        properties: {
          priority: 100
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '80'
          sourceAddressPrefix: '*'
          destinationAddressPrefix: '*'
        }
      }
      {
        name: 'AllowHttpsInbound'
        properties: {
          priority: 110
          direction: 'Inbound'
          access: 'Allow'
          protocol: 'Tcp'
          sourcePortRange: '*'
          destinationPortRange: '443'
          sourceAddressPrefix: '*'
          destinationAddressPrefix: '*'
        }
      }
    ]
  }
}

// Shared subnet configuration, including ACA delegation, is owned here.
resource vnet 'Microsoft.Network/virtualNetworks@2024-05-01' = {
  name: vnetName
  location: location
  properties: {
    addressSpace: {
      addressPrefixes: [
        '10.40.0.0/16'
      ]
    }
    subnets: [
      {
        name: 'aks-subnet'
        properties: {
          addressPrefix: '10.40.16.0/20'
          networkSecurityGroup: {
            id: aksSubnetNsg.id
          }
        }
      }
      {
        name: 'foundry-aks-subnet'
        properties: {
          addressPrefix: '10.40.4.0/22'
          networkSecurityGroup: {
            id: foundryAksSubnetNsg.id
          }
        }
      }
      {
        name: 'aca-subnet'
        properties: {
          addressPrefix: '10.40.32.0/23'
          delegations: [
            {
              name: 'aca-environments'
              properties: {
                serviceName: 'Microsoft.App/environments'
              }
            }
          ]
        }
      }
      {
        name: 'private-link-subnet'
        properties: {
          addressPrefix: '10.40.1.0/24'
          privateEndpointNetworkPolicies: 'Disabled'
        }
      }
    ]
  }
}

module storagePrivateLink 'storage-private-link.bicep' = {
  name: 'storage-private-link'
  params: {
    location: location
    vnetId: vnet.id
    privateEndpointSubnetId: '${vnet.id}/subnets/private-link-subnet'
    storageAccountName: storage.name
  }
}

// ── Azure Key Vault (RBAC-enabled) ───────────────────────────────────────────
resource keyVault 'Microsoft.KeyVault/vaults@2023-07-01' = {
  name: keyVaultName
  location: location
  properties: {
    tenantId: tenantId
    sku: {
      family: 'A'
      name: 'standard'
    }
    enableRbacAuthorization: true
    enableSoftDelete: true
    enablePurgeProtection: true
    publicNetworkAccess: 'Enabled'
  }
}

// ── Azure Container Registry ─────────────────────────────────────────────────
resource acr 'Microsoft.ContainerRegistry/registries@2023-07-01' = {
  name: acrName
  location: location
  sku: {
    name: 'Standard'
  }
  properties: {
    adminUserEnabled: false
  }
}

// ── Foundry (AIServices) account ─────────────────────────────────────────────
resource foundryAccount 'Microsoft.CognitiveServices/accounts@2026-03-01' = {
  name: foundryResourceName
  location: location
  tags: {
    'azd-env-name': azdEnvName
  }
  sku: {
    name: 'S0'
  }
  kind: 'AIServices'
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    apiProperties: {}
    customSubDomainName: foundryResourceName
    networkAcls: {
      defaultAction: 'Allow'
      virtualNetworkRules: []
      ipRules: []
    }
    allowProjectManagement: true
    defaultProject: projectName
    associatedProjects: [
      projectName
    ]
    publicNetworkAccess: 'Enabled'
    disableLocalAuth: true
  }
}

// ── Foundry project ──────────────────────────────────────────────────────────
resource foundryProject 'Microsoft.CognitiveServices/accounts/projects@2026-03-01' = {
  parent: foundryAccount
  name: projectName
  location: location
  identity: {
    type: 'SystemAssigned'
  }
  properties: {
    description: '${projectName} Project'
    displayName: projectName
  }
  dependsOn: [
    foundryModel
  ]
}

// ── Model deployment ─────────────────────────────────────────────────────────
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


//---------------------------------------------------------------------------------
//---------------------------------------------------------------------------------
// API Mamagement provisioning
//

// ── Azure API Management (Basic v2 SKU) ─────────────────────────────────────
resource apim 'Microsoft.ApiManagement/service@2023-05-01-preview' = {
  name: apimName
  location: location
  sku: {
    name: 'BasicV2'
    capacity: 1
  }
  identity: {
    type: 'SystemAssigned, UserAssigned'
    userAssignedIdentities: {
      '${identity.id}': {}
    }
  }
  properties: {
    publisherEmail: apimPublisherEmail
    publisherName: apimPublisherName
    customProperties: {
      'Microsoft.WindowsAzure.ApiManagement.Gateway.Security.Protocols.Tls10': 'false'
      'Microsoft.WindowsAzure.ApiManagement.Gateway.Security.Protocols.Tls11': 'false'
    }
  }
}

// ── RBAC — APIM system-assigned managed identity → Foundry inference ─────────
// Required because foundryAccount.disableLocalAuth = true; APIM authenticates
// to Foundry with Entra ID via its OWN system-assigned managed identity (the
// gateway policy uses <authentication-managed-identity> with no client-id).
resource foundryOpenAiRbac 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundryAccount.id, apim.id, openAiUserRoleId)
  scope: foundryAccount
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', openAiUserRoleId)
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

// Azure AI User (Foundry User) — broader Foundry data-plane access covering the
// Responses API when APIM forwards with the https://ai.azure.com audience.
resource foundryAiUserRbac 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundryAccount.id, apim.id, foundryUserRoleId)
  scope: foundryAccount
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

// ── RBAC — UAMI → Foundry inference ──────────────────────────────────────────
// The same two roles are also granted to the user-assigned managed identity so
// workloads that authenticate as the UAMI (e.g. AKS Workload Identity in
// module-03) can call the Foundry Responses API directly.
resource foundryOpenAiRbacUami 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundryAccount.id, identity.id, openAiUserRoleId)
  scope: foundryAccount
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', openAiUserRoleId)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

resource foundryAiUserRbacUami 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(foundryAccount.id, identity.id, foundryUserRoleId)
  scope: foundryAccount
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// Storage Blob Data Contributor — the UAMI reads/writes agent state JSON blobs
// in the storage account (Blob is the single source of truth for agent state).
resource storageBlobRbacUami 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(storage.id, identity.id, storageBlobDataContributorRoleId)
  scope: storage
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', storageBlobDataContributorRoleId)
    principalId: identity.properties.principalId
    principalType: 'ServicePrincipal'
  }
}

// ── APIM Backend — Foundry hosted-agent inference ────────────────────────────
// The gateway policy routes to this backend via <set-backend-service
// backend-id="foundry-backend" />, making APIM the AI gateway for the
// Foundry model calls.
resource foundryBackend 'Microsoft.ApiManagement/service/backends@2023-05-01-preview' = {
  parent: apim
  name: 'foundry-backend'
  properties: {
    description: 'Foundry AIServices Responses API (openai/v1) backend'
    url: '${foundryAccount.properties.endpoint}api/projects/${foundryProject.name}'
    protocol: 'http'
    tls: {
      validateCertificateChain: true
      validateCertificateName: true
    }
  }
}

// ── APIM AI Gateway API — exposes Foundry OpenAI inference ───────────────────
resource workshopGatewayApi 'Microsoft.ApiManagement/service/apis@2023-05-01-preview' = {
  parent: apim
  name: 'workshop-ai-gateway'
  properties: {
    displayName: 'workshop-ai-gateway'
    description: 'AI gateway exposing the Foundry Responses API (openai/v1/responses) through APIM with caller Entra ID validation and managed-identity backend auth.'
    path: gatewayApiPath
    protocols: [
      'https'
    ]
    subscriptionRequired: false
    // No direct backend-id on the API resource; the named `foundry-backend`
    // is selected in the API policy via <set-backend-service backend-id=... />.
    // serviceUrl (fallback when no backend is set) reuses the backend URL so
    // the endpoint is defined in one place.
    serviceUrl: foundryBackend.properties.url
  }
}

// Responses API: model name is supplied in the request body, so the operation
// has no path parameter. Callers POST /foundry/responses with {"model":"..."}.
resource workshopGatewayResponsesOp 'Microsoft.ApiManagement/service/apis/operations@2023-05-01-preview' = {
  parent: workshopGatewayApi
  name: 'responses'
  properties: {
    displayName: 'responses'
    method: 'POST'
    urlTemplate: '/openai/v1/responses'
  }
}

// Retrieve a previously created response by its ID:
// GET /foundry/responses/{response-id}
resource workshopGatewayGetResponseOp 'Microsoft.ApiManagement/service/apis/operations@2023-05-01-preview' = {
  parent: workshopGatewayApi
  name: 'get-response'
  properties: {
    displayName: 'get-response'
    method: 'GET'
    urlTemplate: '/responses/{response-id}'
    templateParameters: [
      {
        name: 'response-id'
        type: 'string'
        required: true
      }
    ]
  }
}

var gatewayPolicyWithTenant = replace(gatewayPolicyTemplate, '__TENANT_ID__', tenantId)
var gatewayPolicyXml = replace(gatewayPolicyWithTenant, '__LOGIN_ENDPOINT__', entraLoginEndpoint)

resource workshopGatewayPolicy 'Microsoft.ApiManagement/service/apis/policies@2023-05-01-preview' = {
  parent: workshopGatewayApi
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: gatewayPolicyXml
  }
}

// ── Defender for AI ──────────────────────────────────────────────────────────
resource foundryDefender 'Microsoft.CognitiveServices/accounts/defenderForAISettings@2026-03-01' = {
  parent: foundryAccount
  name: 'Default'
  properties: {
    state: 'Enabled'
  }
  dependsOn: [
    foundryProject
  ]
}


// ── Outputs ──────────────────────────────────────────────────────────────────
output storageAccountName string = storage.name
output vnetId string = vnet.id
output aksSubnetId string = '${vnet.id}/subnets/aks-subnet'
output foundryAksSubnetId string = '${vnet.id}/subnets/foundry-aks-subnet'
output acaSubnetId string = '${vnet.id}/subnets/aca-subnet'
output blobPrivateEndpointId string = storagePrivateLink.outputs.privateEndpointId
output blobPrivateDnsZoneId string = storagePrivateLink.outputs.privateDnsZoneId
output apimServiceUrl string = 'https://${apim.properties.gatewayUrl}'
output identityClientId string = identity.properties.clientId
output keyVaultName string = keyVault.name
output keyVaultUri string = keyVault.properties.vaultUri
output acrName string = acr.name
output acrLoginServer string = acr.properties.loginServer
output foundryResourceName string = foundryAccount.name
output foundryProjectName string = foundryProject.name
output foundryProjectId string = foundryProject.id
output foundryProjectEndpoint string = 'https://${foundryResourceName}.services.ai.azure.com/api/projects/${projectName}'
output modelDeploymentName string = foundryModel.name
output apimFoundryBackendName string = foundryBackend.name
output apimFoundryGatewayUrl string = 'https://${apim.properties.gatewayUrl}/${gatewayApiPath}'

// ── Deployment status ────────────────────────────────────────────────────────
// Bicep is declarative and can't print mid-deployment, so surface each
// resource's final provisioning state as a single status object. It is
// reported once the deployment completes (e.g. via `az deployment ... show`).
output deploymentStatus object = {
  storage: storage.properties.provisioningState
  apim: apim.properties.provisioningState
  keyVault: keyVault.properties.provisioningState
  acr: acr.properties.provisioningState
  foundryAccount: foundryAccount.properties.provisioningState
  foundryProject: foundryProject.properties.provisioningState
  foundryModel: foundryModel.properties.provisioningState
}
