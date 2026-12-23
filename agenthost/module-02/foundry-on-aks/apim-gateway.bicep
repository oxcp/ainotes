targetScope = 'resourceGroup'

param apimName string
param accountName string
param projectName string
param tenantId string = subscription().tenantId

var backendName = 'foundry-aks-backend'
var apiPath = 'foundry-aks'
var loginEndpoint = environment().authentication.loginEndpoint
var openAiUserRoleId = '5e0bd9bd-7b93-4f28-af87-19fc36ad61bd'
var foundryUserRoleId = '53ca6127-db72-4b80-b1b0-d745d6d5456d'

resource apim 'Microsoft.ApiManagement/service@2023-05-01-preview' existing = {
  name: apimName
}

resource account 'Microsoft.CognitiveServices/accounts@2026-03-01' existing = {
  name: accountName
}

resource project 'Microsoft.CognitiveServices/accounts/projects@2026-03-01' existing = {
  parent: account
  name: projectName
}

resource apimOpenAiRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(account.id, apim.id, openAiUserRoleId)
  scope: account
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', openAiUserRoleId)
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

resource apimFoundryRole 'Microsoft.Authorization/roleAssignments@2022-04-01' = {
  name: guid(account.id, apim.id, foundryUserRoleId)
  scope: account
  properties: {
    roleDefinitionId: subscriptionResourceId('Microsoft.Authorization/roleDefinitions', foundryUserRoleId)
    principalId: apim.identity.principalId
    principalType: 'ServicePrincipal'
  }
}

resource backend 'Microsoft.ApiManagement/service/backends@2023-05-01-preview' = {
  parent: apim
  name: backendName
  properties: {
    description: 'Foundry on AKS project Responses API backend'
    url: '${account.properties.endpoint}api/projects/${project.name}'
    protocol: 'http'
    tls: {
      validateCertificateChain: true
      validateCertificateName: true
    }
  }
}

resource api 'Microsoft.ApiManagement/service/apis@2023-05-01-preview' = {
  parent: apim
  name: 'foundry-aks-ai-gateway'
  properties: {
    displayName: 'foundry-aks-ai-gateway'
    description: 'Responses API gateway for the Foundry on AKS project'
    path: apiPath
    protocols: [
      'https'
    ]
    subscriptionRequired: false
    serviceUrl: backend.properties.url
  }
}

resource responses 'Microsoft.ApiManagement/service/apis/operations@2023-05-01-preview' = {
  parent: api
  name: 'responses'
  properties: {
    displayName: 'responses'
    method: 'POST'
    urlTemplate: '/openai/v1/responses'
  }
}

resource getResponse 'Microsoft.ApiManagement/service/apis/operations@2023-05-01-preview' = {
  parent: api
  name: 'get-response'
  properties: {
    displayName: 'get-response'
    method: 'GET'
    urlTemplate: '/openai/v1/responses/{response-id}'
    templateParameters: [
      {
        name: 'response-id'
        type: 'string'
        required: true
      }
    ]
  }
}

var policyTemplate = '''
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
    <set-backend-service backend-id="foundry-aks-backend" />
    <authentication-managed-identity resource="https://ai.azure.com" />
  </inbound>
  <backend><base /></backend>
  <outbound><base /></outbound>
  <on-error><base /></on-error>
</policies>
'''
var policyWithTenant = replace(policyTemplate, '__TENANT_ID__', tenantId)
var policy = replace(policyWithTenant, '__LOGIN_ENDPOINT__', loginEndpoint)

resource apiPolicy 'Microsoft.ApiManagement/service/apis/policies@2023-05-01-preview' = {
  parent: api
  name: 'policy'
  properties: {
    format: 'rawxml'
    value: policy
  }
}

output gatewayUrl string = '${apim.properties.gatewayUrl}/${apiPath}'
