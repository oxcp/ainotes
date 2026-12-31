# 模块 1 — 核心基础设施设置（20 分钟）

> 🌐 语言 / Language: [English](README.md) | **中文**

[⬆ 返回研讨会主页](../README_CN.md)

## 概述

预配全部三种智能体托管解决方案共用的 Azure 基础设施：

- 资源组
- Azure Blob 存储
- Azure API 管理
- Azure Key Vault
- Azure 容器注册表
- Entra ID 应用注册
- 用户分配的托管标识
- Microsoft Foundry (AIServices) 帐户
- 共享 VNet `sboxvnet-<SN>` 及 Blob Private Link 连接

Foundry 帐户附带：

- 一个项目
- 一个 `gpt-5.4-mini` 模型部署
- Defender for AI
- 两个 RAI 内容安全策略
- 位于其推理终结点前端的 APIM AI 网关
- 一个符合 Foundry AI Gateway 关联条件的 APIM Basic v2 实例

## 学习目标

- 使用 Bicep IaC 部署共享 Azure 基础设施
- 为 APIM 配置 `validate-jwt` 策略和 Azure OpenAI 后端
- 注册 Entra ID 应用程序并创建用户分配的托管标识
- 创建名为 `foundry-agenthost-<deploymentSN>` 的 Foundry 资源及项目 `maf-agent-prj`
- 部署 `gpt-5.4-mini`（容量 50）并启用 Defender for AI
- 应用 `Microsoft.Default` 和 `Microsoft.DefaultV2` RAI 策略
- 通过 APIM 将 Foundry 推理公开为 AI 网关（后端 + RBAC + API/策略）
- 为 AKS 和 ACA Sandboxes 复用共享子网，在部署运行时之前预配 Blob Private Endpoint 和 DNS

---

## 先决条件
> [!IMPORTANT]
> **注意：** 请从本模块的根目录（`agenthost/module-01/`）运行此 README 中的所有命令。

- 完成[研讨会通用先决条件](../README_CN.md#先决条件研讨会开始前)。
- 已安装 `curl`
- 已安装 `jq`
- 拥有为本模块部署的资源创建角色分配的权限（`Microsoft.Authorization/roleAssignments/write`）。典型选项为 **Owner**，或 **Contributor** 加 **Role Based Access Control Administrator**。

---

## 步骤 1 — 设置环境变量

```bash
export RESOURCE_GROUP="rg-agenthost-workshop"
export LOCATION="eastus2"
```

---

## 步骤 2 — 通过 Bicep 部署基础设施

使用包装器脚本通过**单条命令**部署所有内容（推荐）。该脚本对 `main.bicep` 调用 `az deployment sub create`，为你生成部署后缀并输出结果：

```bash
bash setup.sh
```
> [!TIP]
> 运行 `setup.sh` 前，可根据需要选择覆盖 `main.bicep` 中的参数。

<!-- 或手动运行等效的 Bicep 部署：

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

部署可能需要几分钟（通常为 3～4 分钟）才能完成。部署成功后，你将看到类似以下内容的输出：
```
==> Deployment 'main-8ce97a' complete. Outputs:
{
  "acaSubnetId": {
    "type": "String",
    "value": "/subscriptions/624e6382-1b23-4aa2-b334-0f46ec500ecc/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/virtualNetworks/sboxvnet-8ce97a/subnets/aca-subnet"
  },
  "acrLoginServer": {
    "type": "String",
    "value": "acragenthost8ce97a.azurecr.io"
  },
  "acrName": {
    "type": "String",
    "value": "acragenthost8ce97a"
  },
  "aksSubnetId": {
    "type": "String",
    "value": "/subscriptions/624e6382-1b23-4aa2-b334-0f46ec500ecc/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/virtualNetworks/sboxvnet-8ce97a/subnets/aks-subnet"
  },
  "apimFoundryBackendName": {
    "type": "String",
    "value": "foundry-backend"
  },
  "apimFoundryGatewayUrl": {
    "type": "String",
    "value": "https://https://apim-agenthost-8ce97a.azure-api.net/foundry"
  },
  "apimServiceUrl": {
    "type": "String",
    "value": "https://https://apim-agenthost-8ce97a.azure-api.net"
  },
  "blobPrivateDnsZoneId": {
    "type": "String",
    "value": "/subscriptions/624e6382-1b23-4aa2-b334-0f46ec500ecc/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/privateDnsZones/privatelink.blob.core.windows.net"
  },
  "blobPrivateEndpointId": {
    "type": "String",
    "value": "/subscriptions/624e6382-1b23-4aa2-b334-0f46ec500ecc/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/privateEndpoints/pe-stcagenthost8ce97a-blob"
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
    "value": "https://foundry-agenthost-8ce97a.services.ai.azure.com/api/projects/maf-agent-prj"
  },
  "foundryProjectId": {
    "type": "String",
    "value": "/subscriptions/624e6382-1b23-4aa2-b334-0f46ec500ecc/resourceGroups/rg-agenthost-workshop/providers/Microsoft.CognitiveServices/accounts/foundry-agenthost-8ce97a/projects/maf-agent-prj"
  },
  "foundryProjectName": {
    "type": "String",
    "value": "maf-agent-prj"
  },
  "foundryResourceName": {
    "type": "String",
    "value": "foundry-agenthost-8ce97a"
  },
  "identityClientId": {
    "type": "String",
    "value": "2a00752e-d299-42ae-ad6e-2119d91a7a8d"
  },
  "keyVaultName": {
    "type": "String",
    "value": "kv-agenthost-8ce97a"
  },
  "keyVaultUri": {
    "type": "String",
    "value": "https://kv-agenthost-8ce97a.vault.azure.net/"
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
    "value": "stcagenthost8ce97a"
  },
  "vnetId": {
    "type": "String",
    "value": "/subscriptions/624e6382-1b23-4aa2-b334-0f46ec500ecc/resourceGroups/rg-agenthost-workshop/providers/Microsoft.Network/virtualNetworks/sboxvnet-8ce97a"
  }
}
Template deployed successfully.
Next:
1. Verify the APIM works as standalone gateway by accessing the API through the APIM endpoint.
2. Add the APIM to the Foundry project as a Foundry Native AI Gateway.

```

模板部署后，资源组将创建完成，其中包含以下资源：
![module-01-bicep_deployed](../pic/module-01-bicep_deployed.png)


> [!NOTE]
> **供参考，该模板将部署和配置以下资源：**
> 1. 供后续模块中的工作负载使用的**用户分配的托管标识 (UAMI)**。它将获得 Foundry 推理和智能体状态存储帐户的访问权限。
> 2. 使用 Standard LRS 和 Cool 访问层的 **Azure 存储帐户**，仅允许 HTTPS 访问、使用 TLS 1.2，并禁用公共 Blob 访问。启用 Blob 版本控制，并创建专用容器 `agent-state` 用于持久保存智能体状态。Module 06 在该已有账户中创建自己的私有 `data` 容器；Module 01 不创建它，也不删除任何已有容器或数据。
> 3. 使用 Standard 层的 **Azure Key Vault**，启用 RBAC 授权、软删除、清除保护和公共网络访问。
> 4. 使用 Standard 层且禁用管理员帐户的 **Azure 容器注册表 (ACR)**。
> 5. 类型为 `AIServices` 的 **Microsoft Foundry 帐户** `foundry-agenthost-<deploymentSN>`，配有系统分配的托管标识，禁用本地密钥身份验证，启用项目管理和公共网络访问。
> 6. **Foundry 项目** `maf-agent-prj`，配置为该帐户的默认及关联项目，并分配其自己的系统分配托管标识。
> 7. **模型部署** `gpt-5.4-mini`，使用指定的模型版本、容量为 50 的 Global Standard SKU、自动升级至新的默认版本，并应用 `Microsoft.DefaultV2` RAI 策略。
> 8. **Defender for AI**，在项目创建后于 Foundry 帐户上启用。
> 9. 使用 Basic v2 层的 **Azure API 管理 (APIM)** `apim-agenthost-<deploymentSN>`，同时配有系统分配和用户分配的托管标识。TLS 1.0 和 TLS 1.1 已禁用。
> 10. **RBAC 分配**：向 APIM 的系统分配托管标识和 module-01 UAMI 授予 Foundry 帐户上的 **Cognitive Services OpenAI User** 和 **Azure AI User**。UAMI 还获得存储帐户上的 **Storage Blob Data Contributor**。
> 11. **APIM 后端** `foundry-backend`，指向 Foundry 项目终结点，并验证后端 TLS 证书和主机名。
> 12. 路径为 `/foundry` 的 **APIM API** `workshop-ai-gateway`，禁用订阅密钥，并包含两个操作：`responses` (`POST /openai/v1/responses`) 和 `get-response` (`GET /responses/{response-id}`)。
> 13. **APIM API 策略**：使用 `validate-jwt` 验证调用方的 Entra ID 令牌、选择 `foundry-backend`，并通过 `authentication-managed-identity` 使用 `https://ai.azure.com` 资源，以 APIM 的系统分配托管标识向 Foundry 进行身份验证。
> 14. **共享 VNet** `sboxvnet-<SN>`（`10.40.0.0/16`）位于研讨会资源组，包含 `aks-subnet`（`10.40.16.0/20`，关联 `sboxvnet-<SN>-aks-nsg` 且默认放通 TCP 80 端口入站）、`foundry-aks-subnet`（`10.40.4.0/22`，关联 `sboxvnet-<SN>-foundry-aks-nsg` 且默认放通 TCP 80 和 443 端口入站）、`aca-subnet`（`10.40.32.0/23`，已委派给 **`Microsoft.App/environments`**）和 `private-link-subnet`（`10.40.1.0/24`）。
> 15. **Blob Private Endpoint** 位于 `private-link-subnet`，并配置 `privatelink.blob.core.windows.net` Private DNS 区域、VNet 链接及 DNS 区域组。这**不会**改变 Storage 帐户的公共网络访问策略。Blob/容器的私有访问权限与公共网络访问是不同设置。

对于已有部署，使用 Foundry on AKS 前需要添加新子网。参见 [Foundry on AKS 先决条件](../module-02/foundry-on-aks/README_CN.md#先决条件)，添加前应检查地址范围是否冲突。

<!--
### 共享网络与 Blob Private Link

`setup.sh` / `core.bicep` 已部署这些连接，并将 `aca-subnet` 委派给 `Microsoft.App/environments`。

VNet 与其它资源使用相同的部署后缀，例如资源组标记为 `deploymentSN=abc123` 时，VNet 名称为 `sboxvnet-abc123`。

> [!CAUTION]
> 重新部署会创建带后缀的 VNet，不会重命名已有的无后缀 VNet，也不会迁移其 AKS/ACA 连接。切换网络之前，请先规划依赖工作负载的迁移或重建。


**仅在修复或重新应用时**，从本模块运行：

```bash
bash deploy-storage-private-link.sh
```

辅助脚本复用已有的共享 VNet 和 `private-link-subnet`，不依赖 AKS。在任一已连接的运行时中，标准 `https://<storage-account>.blob.core.windows.net` 主机名通过 Private DNS 解析为 Blob Private Endpoint。仍需数据平面 RBAC 授权。
-->

模板部署后，可随时用以下命令检索所需的属性值：
```bash
export SN=$(az group show --resource-group "$RESOURCE_GROUP" --query "tags.deploymentSN" --output tsv 2>/dev/null | tr -d "\r\n" || echo "")

az deployment sub show \
  --name main-$SN \
  --query "properties.outputs.{endpoint:foundryProjectEndpoint.value, model:modelDeploymentName.value, gateway:apimFoundryGatewayUrl.value, backend:apimFoundryBackendName.value}"

```

---

## 步骤 3 — 验证 APIM 作为独立网关

在资源组中单击 APIM 并进入 APIM 门户，你将看到已添加指向 Foundry 项目终结点的 API `workshop-ai-gateway`：
![module-01-standalone-gw](../pic/module-01-standalone-gw.png)

转到 **Backends**，你将看到还添加了名为 `foundry-backend` 的后端：
![module-01-standalone-gw-backend](../pic/module-01-standalone-gw-backend.png)

系统自动定义了两个操作（/responses、/get-response），并包含模板中定义的 `validate-jwt` 等入站处理策略：
![module-01-standalone-gw-ops+policies](../pic/module-01-standalone-gw-ops+policies.png)

现在，APIM 可以作为独立网关验证智能体调用，并将其转发给 Foundry 模型。

让我们进行一次调用，验证端到端调用是否正常。为向 APIM 进行身份验证，调用方必须发送自己的 Entra ID 令牌；APIM 使用 `validate-jwt` 策略验证该令牌，并通过已拥有 Foundry RBAC 的托管标识将请求转发给 Foundry：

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
你应看到类似以下内容的输出：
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

此响应确认已部署的 APIM 实例可作为独立网关运行：它会验证智能体请求，并将已授权的请求转发到 Foundry 后端。

---

<!--
## 步骤 4 — 将 APIM 作为原生 AI 网关添加到 Foundry 项目

在 module-02 中，智能体作为 Foundry 托管智能体运行。它们可通过以下任一路由模式访问 Foundry 项目终结点：

| APIM 运行模式 | 调用流 |
|---|---|
| 独立网关 | 智能体 → APIM → Foundry 项目终结点 → Foundry 项目模型 |
| Foundry 原生 AI 网关 | 智能体 → Foundry 项目终结点 → Foundry 原生 AI 网关 (APIM) → Foundry 项目模型 |

> [!TIP]
>
> 由于 Foundry 托管智能体在 Foundry 项目内运行，因此可以使用项目的信任上下文访问其模型终结点。无需单独向每个托管智能体标识分配 `Foundry User` 角色，从而简化访问管理。
>
> 在 module-03 和 module-04 中，智能体在 Foundry 外部的 AKS 或 Azure Container Apps Sandboxes 中运行。直接调用 Foundry 项目终结点将要求每个外部智能体标识都具有 `Foundry User` 角色，这会增加管理开销，并可能在大规模场景中带来安全隐患。更易于管理的方法是使用集中治理的 APIM 实例：APIM 通过其 `validate-jwt` 策略验证每个智能体令牌，并使用自己的托管标识将已授权请求转发到 Foundry。
>
> Module-02 演示两种模式。Modules 03 和 04 使用独立网关模式。

要将 APIM 配置为 Foundry 项目的原生 AI 网关，请手动完成以下步骤：

1. 转到 Microsoft Foundry 门户，在左上角的下拉菜单中选择 “View all resources”：
![module-01-foundry-view-all-resources](../pic/module-01-foundry-view-all-resources.png)

2. 在资源列表中进入项目 maf-agent-prj，其父资源为 `foundry-agenthost-<deploymentSN>`。
![module-02-resource_list_in_foundry](../pic/module-02-resource_list_in_foundry.png)

3. 在 `maf-agent-prj` 项目面板中，转到顶部菜单栏中的 **“Manage”**。在左侧面板中打开 **AI Gateway**。
4. 选择 **Add AI Gateway**。
5. 在 **AI Foundry resource** 下，从下拉列表中选择上一步创建的 Foundry 项目 `foundry-agenthost-<deploymentSN>`。
6. 选择 **Use existing**。
7. 选择已部署的 APIM `apim-agenthost-<deploymentSN>` 实例，然后单击 **Add**。

8. 在结果 **“Gateway name”** 列表中打开网关条目，并验证 Foundry 项目是否已自动添加到该网关。
![module-01-AIGW-added](../pic/module-01-AIGW-added.png)

9. 在 Azure 门户中打开 APIM 实例，验证系统是否自动添加了新的 API。仅当 APIM 在 module-02 中作为 Foundry 原生 AI 网关运行时，才会使用此 API：
![module-01-AIGW-added-APIM-API-added](../pic/module-01-AIGW-added-APIM-API-added.png)

---
-->
## 本模块中的文件

| 文件 | 说明 |
|---|---|
| `setup.sh` | 运行 `main.bicep` 订阅部署（`az deployment sub create`）并输出结果的一步式包装器 |
| `main.bicep` | Bicep 订阅范围入口点（创建资源组并调用 core.bicep） |
| `core.bicep` | 所有共享 Azure 资源（VNet/子网、Blob Private Link/DNS、Storage、APIM Basic v2、Key Vault、ACR、UAMI）**以及** Foundry 堆栈（帐户、项目、`gpt-5.4-mini`、Defender for AI、APIM AI 网关）的 Bicep IaC 模板 |
| `deploy-storage-private-link.sh` | 在已有共享 VNet 中修复或重新应用 Blob Private Link 的辅助脚本，不依赖 AKS |
| `storage-private-link.bicep` | Blob Private Endpoint、Private DNS 区域、VNet 链接及 DNS 区域组；由 `core.bicep` 默认部署 |

---
## 下一步

后续模块在设计上彼此独立。在确认完成本模块创建共享基础设施后，可以前往后续任意模块继续练习：

- 前往 [模块 2 — 解决方案 A：Foundry 托管智能体](../module-02/README_CN.md)，使用 `azd` 在预配的 Foundry 项目中部署托管智能体，或保持 Foundry 项目管理智能体，但把智能体运行于自管理的 AKS 集群的托管方式。

- 前往 [模块 3 — 解决方案 B：AKS + agent-sandbox 沙盒运行时](../module-03/README_CN.md)，在 Azure Kubernetes Service（AKS）中基于Kata microVM，部署和运行智能体，并通过 APIM 独立网关访问 Foundry 模型。

- 前往 [模块 4 - 解决方案 C：ACA 沙盒运行时](../module-04/README_CN.md)，在 Azure Container Apps Sandboxes 中运行智能体，配置 SandboxGroup 与停止快照以保持运行状态，并通过 APIM 独立网关访问 Foundry 模型。

- 前往 [模块 6 - 多智能体业务场景](../module-06/readme_CN.md)，练习基于多智能体间协作，创建、存储和检索向量化数据和结构化数据，并通过 APIM 独立网关访问 Foundry 模型。

> [!tip]
> 尽管 `模块 6` 不必须依赖 `模块 4`，因 `模块 6` 使用 `ACA Sandbox` 运行多智能体，仍然建议先完成 `模块 4` 后再继续 `模块 6`。

---

[⬆ 返回研讨会主页](../README_CN.md)
