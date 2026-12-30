# Module 1 — Core Infrastructure Setup (30 min)

> 🌐 语言 / Language: **English** | [中文](README_CN.md)

[⬆ Back to Workshop Home](../readme.md)

## Overview

Provision the shared Azure infrastructure used by all three agent hosting solutions:

- Resource Group
- Azure Blob Storage
- Azure API Management
- Azure Key Vault
- Azure Container Registry
- Entra ID App Registration
- User-Assigned Managed Identity
- Microsoft Foundry (AIServices) account
- Shared VNet `sboxvnet-<SN>` and Blob Private Link connectivity

The Foundry account ships with:

- A project
- A `gpt-5.4-mini` model deployment
- Defender for AI
- Two RAI content-safety policies
- The APIM AI gateway that fronts its inference endpoint
- An APIM Basic v2 instance that is eligible for Foundry AI Gateway association

## Learning Objectives

- Deploy shared Azure infrastructure using Bicep IaC
- Configure APIM with a `validate-jwt` policy and Azure OpenAI backend
- Register an Entra ID application and create a User-Assigned Managed Identity
- Create a Foundry resource named `foundry-agenthost-<deploymentSN>` with the project `maf-agent-prj`
- Deploy `gpt-5.4-mini` (capacity 50) and enable Defender for AI
- Apply the `Microsoft.Default` and `Microsoft.DefaultV2` RAI policies
- Expose Foundry inference through APIM as an AI gateway (backend + RBAC + API/policy)
- Reuse shared subnets for AKS and ACA Sandboxes, with Blob Private Endpoint and DNS provisioned before either runtime

---

## Prerequisites
> [!IMPORTANT]
> **Note:** Run all commands in this README from this module's root directory (`agenthost/module-01/`).

- Complete the [common workshop prerequisites](../readme.md#prerequisites-before-workshop).
- `curl` installed
- `jq` installed
- Permission to create role assignments (`Microsoft.Authorization/roleAssignments/write`) for the resources deployed by this module. Typical options are **Owner**, or **Contributor** plus **Role Based Access Control Administrator**.

---

## Step 1 — Set Environment Variables

```bash
export RESOURCE_GROUP="rg-agenthost-workshop"
export LOCATION="eastus2"
```

---

## Step 2 — Deploy Infrastructure via Bicep

Deploy everything with a **single command** by using the wrapper script (recommended). The script calls `az deployment sub create` on `main.bicep`, generates the deployment suffix for you, and prints the outputs:

```bash
bash setup.sh
```
> [!TIP]
> Before running `setup.sh`, you can optionally override parameters in `main.bicep` as needed.

<!-- Or run the equivalent Bicep deployment manually:

```bash
export SN=$(openssl rand -hex 3); echo $SN

az deployment sub create \
  --name "main-$SN" \
  --location "$LOCATION" \
  --template-file main.bicep \
  --parameters \
      resourceGroupName="$RESOURCE_GROUP" \
      location="$LOCATION" \
      deploymentSN="$SN"

``` -->

The deployment may take several minutes (ususally 3~4 minutes) to complete. After a successful deployment, you will see output similar to the following:
```
==> Deployment 'main-<deploymentSN>' complete. Outputs:
{
  "acaSubnetId": {
    "type": "String",
    "value": "/subscriptions/<subscription-id>/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/virtualNetworks/sboxvnet-<deploymentSN>/subnets/aca-subnet"
  },
  "acrLoginServer": {
    "type": "String",
    "value": "acragenthost<deploymentSN>.azurecr.io"
  },
  "acrName": {
    "type": "String",
    "value": "acragenthost<deploymentSN>"
  },
  "aksSubnetId": {
    "type": "String",
    "value": "/subscriptions/<subscription-id>/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/virtualNetworks/sboxvnet-<deploymentSN>/subnets/aks-subnet"
  },
  "apimFoundryBackendName": {
    "type": "String",
    "value": "foundry-backend"
  },
  "apimFoundryGatewayUrl": {
    "type": "String",
    "value": "https://apim-agenthost-<deploymentSN>.azure-api.net/foundry"
  },
  "apimServiceUrl": {
    "type": "String",
    "value": "https://apim-agenthost-<deploymentSN>.azure-api.net"
  },
  "blobPrivateDnsZoneId": {
    "type": "String",
    "value": "/subscriptions/<subscription-id>/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
  },
  "blobPrivateEndpointId": {
    "type": "String",
    "value": "/subscriptions/<subscription-id>/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/privateEndpoints/pe-stcagenthost<deploymentSN>-blob"
  },
  "deploymentStatus": {
    "type": "Object",
    "value": {
      "acr": "Succeeded",
      "apim": "Succeeded",
      "foundryAccount": "Succeeded",
      "foundryModel": "Succeeded",
      "foundryProject": "Succeeded",
      "keyVault": "Succeeded",
      "storage": "Succeeded"
    }
  },
  "foundryProjectEndpoint": {
    "type": "String",
    "value": "https://foundry-agenthost-<deploymentSN>.services.ai.azure.com/api/projects/maf-agent-prj"
  },
  "foundryProjectId": {
    "type": "String",
    "value": "/subscriptions/<subscription-id>/resourceGroups/rg-agenthost-workshop/providers/Microsoft.CognitiveServices/accounts/foundry-agenthost-<deploymentSN>/projects/maf-agent-prj"
  },
  "foundryProjectName": {
    "type": "String",
    "value": "maf-agent-prj"
  },
  "foundryResourceName": {
    "type": "String",
    "value": "foundry-agenthost-<deploymentSN>"
  },
  "identityClientId": {
    "type": "String",
    "value": "<identity-client-id>"
  },
  "keyVaultName": {
    "type": "String",
    "value": "kv-agenthost-<deploymentSN>"
  },
  "keyVaultUri": {
    "type": "String",
    "value": "https://kv-agenthost-<deploymentSN>.vault.azure.net/"
  },
  "modelDeploymentName": {
    "type": "String",
    "value": "gpt-5.4-mini"
  },
  "resourceGroupName": {
    "type": "String",
    "value": "rg-agenthost-workshop"
  },
  "storageAccountName": {
    "type": "String",
    "value": "stcagenthost<deploymentSN>"
  },
  "vnetId": {
    "type": "String",
    "value": "/subscriptions/<subscription-id>/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/virtualNetworks/sboxvnet-<deploymentSN>"
  }
}
Template deployed successfully.
Next:
1. Verify the APIM works as standalone gateway by accessing the API through the APIM endpoint.
2. Add the APIM to the Foundry project as a Foundry Native AI Gateway.
```

After the template deployed, you have a resource group created with below resources in it:
![module-01-bicep_deployed](../pic/module-01-bicep_deployed.png)


> [!NOTE]
> **For reference, the template deploys and configures the following resources:**
> 1. **User-assigned managed identity (UAMI)** for workloads in later modules. It receives access to Foundry inference and the agent-state storage account.
> 2. **Azure Storage account** using Standard LRS and the Cool access tier, with HTTPS-only access, TLS 1.2, and public blob access disabled. Blob versioning is enabled, and the private `agent-state` container stores durable agent state. Module 06 creates its private `data` container in this existing account; Module 01 does not create it or delete any existing containers/data.
> 3. **Azure Key Vault** using the Standard tier, with RBAC authorization, soft delete, purge protection, and public network access enabled.
> 4. **Azure Container Registry (ACR)** using the Standard tier, with the administrator account disabled.
> 5. **Microsoft Foundry account** `foundry-agenthost-<deploymentSN>` of kind `AIServices`, with a system-assigned managed identity, local key authentication disabled, project management enabled, and public network access enabled.
> 6. **Foundry project** `maf-agent-prj`, configured as the account's default and associated project and assigned its own system-assigned managed identity.
> 7. **Model deployment** `gpt-5.4-mini`, using the specified model version, the Global Standard SKU with capacity 50, automatic upgrades to new default versions, and the `Microsoft.DefaultV2` RAI policy.
> 8. **Defender for AI**, enabled on the Foundry account after the project is created.
> 9. **Azure API Management (APIM)** `apim-agenthost-<deploymentSN>` using the Basic v2 tier, with both system-assigned and user-assigned managed identities. TLS 1.0 and TLS 1.1 are disabled.
> 10. **RBAC assignments** granting **Cognitive Services OpenAI User** and **Azure AI User** on the Foundry account to both the APIM system-assigned managed identity and the module-01 UAMI. The UAMI also receives **Storage Blob Data Contributor** on the storage account.
> 11. **APIM backend** `foundry-backend`, which points to the Foundry project endpoint and validates the backend TLS certificate and hostname.
> 12. **APIM API** `workshop-ai-gateway` at path `/foundry`, with subscription keys disabled and two operations: `responses` (`POST /openai/v1/responses`) and `get-response` (`GET /responses/{response-id}`).
> 13. **APIM API policy** that validates the caller's Entra ID token with `validate-jwt`, selects `foundry-backend`, and authenticates to Foundry as the APIM system-assigned managed identity through `authentication-managed-identity` using the `https://ai.azure.com` resource.
> 14. **Shared VNet** `sboxvnet-<SN>` (`10.40.0.0/16`) in the workshop resource group, with `aks-subnet` (`10.40.16.0/20`, attached to `sboxvnet-<SN>-aks-nsg` allowing inbound TCP port 80 by default), `foundry-aks-subnet` (`10.40.4.0/22`, attached to `sboxvnet-<SN>-foundry-aks-nsg` allowing inbound TCP ports 80 and 443 by default), `aca-subnet` (`10.40.32.0/23`, delegated to **`Microsoft.App/environments`**), and `private-link-subnet` (`10.40.1.0/24`).
> 15. **Blob Private Endpoint** in `private-link-subnet`, plus the `privatelink.blob.core.windows.net` Private DNS zone, VNet link, and DNS zone group. This does **not** change the Storage account's public network access policy. Private blob/container access and public network access are separate settings.

Existing deployments need the new subnet added before using Foundry on AKS. See the [Foundry on AKS prerequisites](../module-02/foundry-on-aks/README.md#prerequisites); check for address-range conflicts before adding it.

<!--
### Shared networking and Blob Private Link

`setup.sh` / `core.bicep` already provisions this connectivity and delegates `aca-subnet` to `Microsoft.App/environments`.

The VNet uses the same deployment suffix as the other resources, for example `sboxvnet-abc123` for the resource group's `deploymentSN=abc123` tag.

> [!CAUTION]
> Redeploying creates the suffixed VNet; it does not rename an existing unsuffixed VNet or move its AKS/ACA connections. Plan migration or recreation of dependent workloads before switching networks.


For **repair/reapply only**, run from this module:

```bash
bash deploy-storage-private-link.sh
```

The helper reuses the existing shared VNet and `private-link-subnet`; it has no AKS dependency. From either connected runtime, the standard `https://<storage-account>.blob.core.windows.net` hostname resolves through Private DNS to the Blob Private Endpoint. Data-plane RBAC is still required.
-->

After the template deployment, you can retrieve the required property values at any time:
```bash
export SN=$(az group show --resource-group "$RESOURCE_GROUP" --query "tags.deploymentSN" --output tsv 2>/dev/null | tr -d "\r\n" || echo "")

az deployment sub show \
  --name main-$SN \
  --query "properties.outputs.{endpoint:foundryProjectEndpoint.value, model:modelDeploymentName.value, gateway:apimFoundryGatewayUrl.value, backend:apimFoundryBackendName.value}"

```

---

## Step 3 — Verify APIM as a standalone gateway

In the resource group, click the APIM and enter the APIM portal, you will see an API `workshop-ai-gateway` is added with pointing to the Foundry project endpoint:
![module-01-standalone-gw](../pic/module-01-standalone-gw.png)

Go to the **Backends**, you will see a backend called `foundry-backend` is also added:
![module-01-standalone-gw-backend](../pic/module-01-standalone-gw-backend.png)

There are 2 operations are automatically defined ( /responses, /get-response), with the inbound processing policies like `validate-jwt` we defined in the template:
![module-01-standalone-gw-ops+policies](../pic/module-01-standalone-gw-ops+policies.png)

Now the APIM can work as a standalone gateway to validate agent calls and forward to the Foundry models.

Let's make a call to verify the end-to-end call works. To authenticate to the APIM，the caller must send its own Entra ID token, and the APIM validates the token with `validate-jwt` policy and forwards the request to Foundry using its managed identity which has the Foundry RBAC:

```bash
export SN=$(az group show --resource-group "$RESOURCE_GROUP" --query "tags.deploymentSN" --output tsv 2>/dev/null | tr -d "\r\n" || echo "")

export ACCESSTOKEN=$(az account get-access-token --query accessToken -o tsv | tr -d '\r\n')

curl -s -X POST \
  "https://apim-agenthost-${SN}.azure-api.net/foundry/openai/v1/responses" \
  -H "Authorization: Bearer $ACCESSTOKEN" \
  -H "Content-Type: application/json" \
  -d '{
    "model":"gpt-5.4-mini",
    "input":"Hello through the APIM AI gateway"
  }' \
| jq -r '.output'

```
You should see output similar to the following:
```text
[
  {
    "type": "message",
    "id": "msg_094f276e62fae6ff006a5afcf4c690819685e624b6211a6c2d",
    "response_id": "resp_094f276e62fae6ff006a5afcf47f2081968f90d4187a8cb827",
    "phase": "final_answer",
    "role": "assistant",
    "content": [
      {
        "type": "output_text",
        "text": "Hello! I’m here and ready to help through the APIM AI gateway. What can I do for you today?",
        "annotations": [],
        "logprobs": []
      }
    ],
    "status": "completed"
  }
]
```

This response confirms that the deployed APIM instance can operate as a standalone gateway: it validates agent requests and forwards authorized requests to the Foundry backend.

---

<!--
## Step 4 — Add APIM to the Foundry project as a native AI gateway

In module-02, agents run as Foundry hosted agents. They can access the Foundry project endpoints through either of the following routing modes:

| APIM operating mode | Call flow |
|---|---|
| Standalone gateway | Agent → APIM → Foundry project endpoint → Foundry project models |
| Foundry native AI gateway | Agent → Foundry project endpoint → Foundry native AI gateway (APIM) → Foundry project models |

> [!TIP]
>
> Because Foundry hosted agents run within the Foundry project, they can use the project's trust context to access its model endpoints. You do not need to assign the `Foundry User` role separately to every hosted-agent identity, which simplifies access management.
>
> In module-03 and module-04, agents run outside Foundry in AKS or Azure Container Apps Sandboxes. Calling the Foundry project endpoint directly would require each external agent identity to have the `Foundry User` role, which increases administrative overhead and can introduce security concerns at scale. A more manageable approach is to use a centrally governed APIM instance: APIM validates each agent token through its `validate-jwt` policy and forwards authorized requests to Foundry using its own managed identity.
>
> Module-02 demonstrates both modes. Modules 03 and 04 use the standalone gateway mode.

To configure APIM as the Foundry project's native AI gateway, complete the following steps manually:

1. Go to the Microsoft Foundry portal, in the top-left drop down menu, select "View all resources":
![module-01-foundry-view-all-resources](../pic/module-01-foundry-view-all-resources.png)

2. In the resources list enter your project maf-agent-prj whose Parent resource is `foundry-agenthost-<deploymentSN>`.
![module-02-resource_list_in_foundry](../pic/module-02-resource_list_in_foundry.png)

3. In the `maf-agent-prj` project panel, go to **"Manage"** in the top meanu bar. In the left panel, open **AI Gateway**.
4. Select **Add AI Gateway**.
5. Under **AI Foundry resource**, select the Foundry project created in the previous step, `foundry-agenthost-<deploymentSN>`, from the drop-down list.
6. Choose **Use existing**.
7. Select the deployed APIM `apim-agenthost-<deploymentSN>` instance, then click **Add**.

8. In the result **"Gateway name"** list, open the gateway entry and verify that the Foundry project is automatically added to the gateway.
![module-01-AIGW-added](../pic/module-01-AIGW-added.png)

9. Open the APIM instance in the Azure portal and verify that a new API was added automatically. This API will only be used when the APIM works as Foundry native AI gateway in module-02:
![module-01-AIGW-added-APIM-API-added](../pic/module-01-AIGW-added-APIM-API-added.png)

---
-->
## Files in This Module

| File | Description |
|---|---|
| `setup.sh` | One-step wrapper that runs the `main.bicep` subscription deployment (`az deployment sub create`) and prints the outputs |
| `main.bicep` | Bicep subscription-scoped entry point (creates Resource Group, calls core.bicep) |
| `core.bicep` | Bicep IaC template for all shared Azure resources (VNet/subnets, Blob Private Link/DNS, Storage, APIM Basic v2, Key Vault, ACR, UAMI) **and** the Foundry stack (account, project, `gpt-5.4-mini`, Defender for AI, APIM AI gateway) |
| `deploy-storage-private-link.sh` | Repair/reapply helper for Blob Private Link in the existing shared VNet; no AKS dependency |
| `storage-private-link.bicep` | Blob Private Endpoint, Private DNS zone, VNet link, and DNS zone group; deployed by default from `core.bicep` |

---
## Next Step

The subsequent modules are designed to be independent. After confirming that this module has created the shared infrastructure, continue with any of the following modules:

- Go to [Module 2 — Solution A: Foundry Hosted Agent](../module-02/README.md) to deploy a hosted agent with `azd` in the provisioned Foundry project, or keep agent management in the Foundry project while hosting the agent on a customer-managed AKS cluster.

- Go to [Module 3 — Solution B: AKS + agent-sandbox Sandbox Runtime](../module-03/README.md) to deploy and run an agent using Kata microVMs on Azure Kubernetes Service (AKS), and access Foundry models through the standalone APIM gateway.

- Go to [Module 4 — Solution C: ACA Sandbox Runtime](../module-04/README.md) to run an agent in Azure Container Apps Sandboxes, configure its SandboxGroup and use snapshots on stop to preserve runtime state, and access Foundry models through the standalone APIM gateway.

- Go to [Module 6 — Multi-Agent Business Scenarios](../module-06/readme.md) to practice creating, storing and retrieving vectorized and structured data through multi-agent collaboration, and access Foundry models through the standalone APIM gateway.

> [!tip]
> Although `Module 6` does not require `Module 4`, completing `Module 4` first is still recommended because `Module 6` runs multiple agents in `ACA Sandbox`.

---

[⬆ Back to Workshop Home](../readme.md)
