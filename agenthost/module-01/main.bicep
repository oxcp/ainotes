// main.bicep — Module 1: Core Infrastructure
// Deploys a Resource Group, shared VNet, Blob Storage with Private Link/DNS, APIM,
// Azure Key Vault, Azure Container Registry, a Foundry (AIServices) account
// with project, model deployment, Defender for AI, RAI policies, and the APIM
// AI gateway, Entra ID app registration (via deployment script), and UAMI.
// Deploy with: az deployment sub create --location <loc> --template-file main.bicep --parameters ...

targetScope = 'subscription'

@description('Name of the resource group to create')
param resourceGroupName string = 'rg-agenthost-workshop'

@description('Azure region for all resources')
param location string = 'westus3'

@description('Blob Storage account name (3-24 chars, lowercase alphanumeric)')
param storageAccountName string = 'stcagenthost'

@description('API Management service name')
param apimName string = 'apim-agenthost'

@description('APIM publisher email')
param apimPublisherEmail string = 'admin@example.com'

@description('APIM publisher name')
param apimPublisherName string = 'Agent Hosting Workshop'

@description('User-Assigned Managed Identity name')
param identityName string = 'id-agenthost'

@description('Azure Key Vault name (3-24 chars, alphanumeric and dashes)')
param keyVaultName string = 'kv-agenthost'

@description('Azure Container Registry name (5-50 chars, lowercase alphanumeric)')
param acrName string = 'acragenthost'

@description('Entra ID tenant ID used by the APIM AI gateway validate-jwt policy')
param tenantId string = subscription().tenantId

@description('Audience (App ID URI / client ID) expected in the JWT by the APIM AI gateway')
param apimAudience string = 'api://agenthost'

@description('Foundry (AIServices) resource name prefix')
@minLength(2)
param foundryResourceName string = 'foundry-agenthost'

@description('Foundry project name')
param projectName string = 'maf-agent-prj'

@description('Default azd environment tag applied to the Foundry account')
param azdEnvName string = 'maf-agent-dev'

@description('Model deployment name to create in Foundry')
param modelDeploymentName string = 'gpt-5.4-mini'

@description('Model version to deploy')
param modelVersion string = '2026-03-17'

@description('random deployment suffix from input parameters')
//param deploymentSN string = utcNow('HHmmssfff')
param deploymentSN string

var storageAccountNameWithSN = '${storageAccountName}${deploymentSN}'
var apimNameWithSN = '${apimName}-${deploymentSN}'
var identityNameWithSN = '${identityName}-${deploymentSN}'
var keyVaultNameWithSN = '${keyVaultName}-${deploymentSN}'
var acrNameWithSN = '${acrName}${deploymentSN}'
var foundryResourceNameWithSN = '${foundryResourceName}-${deploymentSN}'
var vnetNameWithSN = 'sboxvnet-${deploymentSN}'

// ── Resource Group ──────────────────────────────────────────────────────────
resource rg 'Microsoft.Resources/resourceGroups@2023-07-01' = {
  name: resourceGroupName
  location: location
  tags: {
    deploymentSN: deploymentSN
  }
}

// ── Resources deployed into the RG ──────────────────────────────────────────
module coreResources 'core.bicep' = {
  name: 'coreResources'
  scope: rg
  params: {
    location: location
    vnetName: vnetNameWithSN
    storageAccountName: storageAccountNameWithSN
    apimName: apimNameWithSN
    apimPublisherEmail: apimPublisherEmail
    apimPublisherName: apimPublisherName
    identityName: identityNameWithSN
    keyVaultName: keyVaultNameWithSN
    acrName: acrNameWithSN
    tenantId: tenantId
    apimAudience: apimAudience
    foundryResourceName: foundryResourceNameWithSN
    projectName: projectName
    azdEnvName: azdEnvName
    modelDeploymentName: modelDeploymentName
    modelVersion: modelVersion
  }
}

output resourceGroupName string = rg.name
output storageAccountName string = coreResources.outputs.storageAccountName
output vnetId string = coreResources.outputs.vnetId
output aksSubnetId string = coreResources.outputs.aksSubnetId
output foundryAksSubnetId string = coreResources.outputs.foundryAksSubnetId
output acaSubnetId string = coreResources.outputs.acaSubnetId
output blobPrivateEndpointId string = coreResources.outputs.blobPrivateEndpointId
output blobPrivateDnsZoneId string = coreResources.outputs.blobPrivateDnsZoneId
output apimServiceUrl string = coreResources.outputs.apimServiceUrl
output identityClientId string = coreResources.outputs.identityClientId
output keyVaultName string = coreResources.outputs.keyVaultName
output keyVaultUri string = coreResources.outputs.keyVaultUri
output acrName string = coreResources.outputs.acrName
output acrLoginServer string = coreResources.outputs.acrLoginServer
output foundryResourceName string = coreResources.outputs.foundryResourceName
output foundryProjectName string = coreResources.outputs.foundryProjectName
output foundryProjectId string = coreResources.outputs.foundryProjectId
output foundryProjectEndpoint string = coreResources.outputs.foundryProjectEndpoint
output modelDeploymentName string = coreResources.outputs.modelDeploymentName
output apimFoundryBackendName string = coreResources.outputs.apimFoundryBackendName
output apimFoundryGatewayUrl string = coreResources.outputs.apimFoundryGatewayUrl
output deploymentStatus object = coreResources.outputs.deploymentStatus
