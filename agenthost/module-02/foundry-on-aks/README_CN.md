# 模块 2 - 方案 2：Foundry 托管智能体（托管于 AKS）

> 🌐 语言 / Language: [English](README.md) | **中文**

[⬆ 返回模块 2 主页](../README_CN.md)

## 概述

本指南练习如何在**用户管理的 Azure Kubernetes Service (AKS)** 上运行 **Microsoft Foundry 托管智能体（BYO-AKS）**。智能体运行在专用的 Azure Linux `KataVmIsolation` 微型 VM 沙箱节点池中，而智能体的版本、终结点、身份与生命周期仍由 Microsoft Foundry 统一管理。

资源要求：
- 复用 module-01 的共享资源（VNet、UAMI、ACR、Blob 专用 DNS 区域与 APIM）
- 创建本模块独立的Foundry 账户和项目、AKS 集群、存储账号，及所需的托管标识、私有访问链接、网络安全组等
- 复用 module-02 的 Agent 源代码（`../agent-src` 中的 Agent 源码）

> [!note]
> **预览：** 自有 AKS 托管 Foundry Agent 目前为预览功能。使用 `--apply` / `-Apply` 或 `APPLY=true` 会创建收费资源、模型部署和 Agent。

## 学习目标

- 配置具备 Azure Linux `KataVmIsolation` 沙箱节点池的 AKS 集群、基于 Private Link 的专用会话快照存储以及最小权限托管身份
- 创建绑定到自有 AKS 的独立 Microsoft Foundry 账户与项目，并配置通过共享 APIM（`/foundry-aks`）的网关路由
- 使用 `azd` 独立部署托管智能体（运行于 BYO-AKS），并完成 AKS 沙箱节点检查、`azd ai agent doctor` 诊断及多轮会话调用验证

---

## 架构与默认值

| 组件 | 配置 |
| --- | --- |
| 资源组 | module-01 的已有资源组 `rg-agenthost-workshop` |
| 区域 | 默认自动读取 module-01 资源组所在区域；必须与共享 VNet 和 AKS 一致 |
| VNet | 已有的 `sboxvnet-<SN>`（`10.40.0.0/16`）；AKS 使用 `foundry-aks-subnet`（`10.40.4.0/22`）；专用终结点使用 `private-link-subnet`（`10.40.1.0/24`） |
| AKS | `aks-foundry-aks-<SN>`；Kubernetes `1.36.3`，Azure CNI Overlay、Azure 网络策略、托管身份、Entra 身份验证 / Azure RBAC、OIDC、Workload Identity |
| 系统节点池 | 一个 `Standard_D4ds_v7` 节点 |
| Agent 节点池 | 一个 `Standard_D8ds_v7` 节点；User 模式、Azure Linux、`KataVmIsolation`，标签 `agents.ai.azure.com/sandbox-node=true` |
| Pod / Service 网段 | `10.244.0.0/16` / `10.81.0.0/16`；DNS Service IP 为 `10.81.0.10` |
| 会话快照存储 | 专用 `stfaks<SN>`（StorageV2、Standard LRS、Hot、HTTPS、TLS 1.2，禁用共享密钥、匿名 Blob、HNS 和公网访问；Azure 存储名不支持 `-`） |
| 存储网络 | 新建 Blob Private Endpoint `pe-stfaks<SN>-blob` 和 DNS 区域组，使用 module-01 已有的专用 DNS 区域及 VNet 链接 |
| ACR | module-01 已有注册表；kubelet 获得 AcrPull |
| Foundry | 新建账户 `foundry-aks-<SN>` 和 `agent-project`，连接本模块 AKS、托管身份与快照资源，并部署 `gpt-5.4-mini` 和共享的托管 Agent 代码 |
| APIM | module-01 已有 APIM；新增 API `/foundry-aks` 和指向新项目的 backend；不改变 module-01 的 `/foundry` API |
| 遥测 | 本模块不创建 Application Insights |

> [!note]
> - 资源名称统一采用 module-01 的 `deploymentSN`（`<SN>`）后缀（`aks-foundry-aks-<SN>`、`foundry-aks-<SN>`、`id-foundry-aks-hosting-<SN>`、`id-foundry-aks-snapshots-<SN>`、`stfaks<SN>`、`pe-stfaks<SN>-blob`），与研讨会其他模块保持一致。
> - AKS 还会创建独立的节点资源组。
> - 重复运行时保持订阅、资源组、区域和 azd 环境不变。脚本会复用本模块的集群与沙箱池，并验证关键设置，但不会升级已有节点池。
> - **仍须确认区域 SKU 容量、配额和预览访问权限。**

## 权限和身份配置

| 身份 | 角色 / 范围 |
| --- | --- |
| AKS 控制平面 UAMI | 复用 module-01 UAMI；在 `foundry-aks-subnet` 上获得 Network Contributor |
| 托管管理 UAMI（Hosting Identity） | AKS 上的 Reader、Kubernetes Extension Contributor；快照工作负载 UAMI 上的 Managed Identity Federated Identity Credential Contributor |
| 快照工作负载 UAMI（Workload Identity） | 快照存储账户上的 Storage Blob Data Contributor |
| AKS kubelet 身份 | 共享 ACR 上的 AcrPull |
| 项目身份 | 共享 ACR 上的 AcrPull |
| 部署者 | 项目上的 Foundry Project Manager；ACR 上的 AcrPush 和 Container Registry Tasks Contributor；AKS 上的 Azure Kubernetes Service RBAC Cluster Admin |
| Agent 实例身份 | 向 APIM 发送 Entra 令牌；本脚本不为其分配账户级模型角色 |
| APIM 系统分配身份 | 新 Foundry 账户上的 Cognitive Services OpenAI User 和 Foundry User |

> [!note]
> - Foundry 安装并维护扩展与联合身份凭据。
> - 不要手动创建快照服务账户，也不要修改 Foundry 管理的 Kubernetes 资源。
> - 快照身份**不是**业务应用或 Agent 身份。

## 先决条件

> [!CAUTION]
> 请从本模块目录 `module-02/foundry-on-aks/` 下，运行本 README 中的命令。

- Linux/WSL Bash 4+ 与 `jq` 1.6+、Azure CLI **2.80.0+**、Azure Developer CLI **1.41.0+**、Git；通过 `az bicep` 使用 Bicep。
- 部署后检查需要 `kubectl` 和 Azure `kubelogin`。
- 订阅级 **Owner**，或 **Contributor + Role Based Access Control Administrator**，并具有注册资源提供程序的权限。
- 已在目标订阅和资源组部署 module-01，保留原始 `deploymentSN` 标签并使用默认资源名称。本模块复用其 VNet、UAMI、ACR、Blob DNS 区域和 APIM。
- AKS 与 Foundry 必须在**同一订阅、同一区域**，快照存储也必须在同一订阅。
- 两个节点池所需的区域 VM 配额，以及 `gpt-5.4-mini` GlobalStandard capacity 50 的模型配额。确认所选区域支持该 Kubernetes 版本和模型。
- `az` 和 `azd` 使用同一 Entra 租户中的同一身份登录；脚本会为 Azure CLI 显式选择指定订阅。服务主体登录时设置 `AZURE_DEPLOYER_OBJECT_ID` 和 `AZURE_DEPLOYER_PRINCIPAL_TYPE=ServicePrincipal`。

> [!note]
> - 本模块采用 GA 的 `KataVmIsolation` 运行时，**不需要额外注册 AKS 预览 feature**。
> - `KataVMIsolationV2Preview` 仅用于可选的 v2 运行时，本模块不启用、也不依赖它。

执行子网检查：
```bash
RESOURCE_GROUP='rg-agenthost-workshop'
SN="$(az group show --name "$RESOURCE_GROUP" --query tags.deploymentSN --output tsv)"
az network vnet subnet list --resource-group "$RESOURCE_GROUP" --vnet-name "sboxvnet-$SN" --output table
```
应该看到输出：
```text
AddressPrefix    Name                 PrivateEndpointNetworkPolicies    PrivateLinkServiceNetworkPolicies    ProvisioningState    ResourceGroup          Purpose
---------------  -------------------  --------------------------------  -----------------------------------  -------------------  ---------------------  ----------------
10.40.16.0/20    aks-subnet           Disabled                          Enabled                              Succeeded            rg-agenthost-workshop
10.40.32.0/23    aca-subnet           Disabled                          Enabled                              Succeeded            rg-agenthost-workshop
10.40.1.0/24     private-link-subnet  Disabled                          Enabled                              Succeeded            rg-agenthost-workshop  PrivateEndpoints
10.40.4.0/22     foundry-aks-subnet   Disabled                          Enabled                              Succeeded            rg-agenthost-workshop
```

如果子网 `foundry-aks-subnet`（10.40.4.0/22）已存在，则跳过此步骤，继续[部署基础设施](#部署基础设施)。<details>
<summary>如果还没有子网 `foundry-aks-subnet`，请展开此处说明并修复</summary>

先检查 VNet，确认 `10.40.4.0/22` 与现有子网或其他网络不重叠，再仅添加缺失子网：

```bash
RESOURCE_GROUP='rg-agenthost-workshop'
SN="$(az group show --name "$RESOURCE_GROUP" --query tags.deploymentSN --output tsv)"

az network vnet subnet create \
    --resource-group "$RESOURCE_GROUP" \
    --vnet-name "sboxvnet-$SN" \
    --name foundry-aks-subnet \
    --address-prefixes 10.40.4.0/22

# 再次检查子网 foundry-aks-subnet 就绪状态
az network vnet subnet list --resource-group "$RESOURCE_GROUP" --vnet-name "sboxvnet-$SN" --output table
```
</details>

在 Linux/WSL Bash 中执行一次：

```bash
azd auth login --use-device-code
az extension add --name aks-preview --upgrade
azd extension install microsoft.foundry --source azd
azd extension install azure.ai.agents
az extension show --name aks-preview --output table
azd extension list
```

## 部署基础设施

在 Linux 或 WSL 中，运行以下命令完成基础设施预配与 `azd` 环境初始化：

```bash
# 仅预览，不调用 Azure。
bash ./setup.sh

# 默认自动使用当前 Azure CLI 订阅与目标资源组所在区域
export AZURE_RESOURCE_GROUP='rg-agenthost-workshop'
bash ./setup.sh --apply
```

[setup.sh](setup.sh) 采用 **显式输入参数 > 环境变量 > 内置默认值**。例如：
1. 显式输入参数优先于环境变量，例如：
```bash
bash ./setup.sh --no-apply --location westus3
bash ./setup.sh --help
```
完整的可覆盖的参数如下：

```bash
bash ./setup.sh --apply \
    --subscription-id '<subscription-id>' \
    --resource-group 'rg-agenthost-workshop' \
    --location 'westus3' \
    --kubernetes-version '1.36.3' \
    --system-node-vm-size 'Standard_D4ds_v7' \
    --sandbox-node-vm-size 'Standard_D8ds_v7' \
    --environment-name 'foundry-on-aks'
```
2. 也支持完全通过环境变量配置：

```bash
APPLY=true bash ./setup.sh
```

3. 当未输入参数，环境变量也未设置时，`setup.sh` 将使用下表默认值：

| Bash 选项 | 环境变量 | 默认值 |
| --- | --- | --- |
| `--subscription-id` | `AZURE_SUBSCRIPTION_ID` | 当前 Azure CLI 订阅 |
| `--resource-group` | `AZURE_RESOURCE_GROUP` | `rg-agenthost-workshop` |
| `--location` | `AZURE_LOCATION` | 目标资源组所在区域 |
| `--kubernetes-version` | `KUBERNETES_VERSION` | `1.36.3` |
| `--system-node-vm-size` | `SYSTEM_NODE_VM_SIZE` | `Standard_D4ds_v7` |
| `--sandbox-node-vm-size` | `SANDBOX_NODE_VM_SIZE` | `Standard_D8ds_v7` |
| `--environment-name` | `AZURE_ENV_NAME` | `foundry-on-aks` |
| `--apply` / `--no-apply` | `APPLY` | `false` |

`APPLY` 接受 `true` 或 `false`（不区分大小写）。即使 `APPLY=true`，显式传入 `--no-apply` 仍会强制仅预览。没有传入部署开关、也没有设置相应环境变量时，脚本只显示解析后的配置，不调用 Azure。

> [!tip]
> `setup.sh` 完成以下部署动作：
> - 复用 module-01 中创建的 VNET 和用于 BYO-AKS 节点的子网，创建 AKS，并为当前部署者授予 AKS 上的 Azure Kubernetes Service RBAC Cluster Admin 角色
> - 部署本模块独立使用的 Foundry 账户、项目、模型部署
> - 配置所需的工作负载身份（Managed Identity：Hosting Identity，Workload Identity），并赋予所需角色权限
> - 复用 module-01 创建的 APIM 资源，在其中配置本模块独立使用的 API、Backend，并授予访问 Foundry 模型所需的权限
> - 创建本模块独立使用的存储账号，以及访问存储账号所需的 private link
> - 创建 azd 环境，绑定 Foundry 项目并写入后续智能体部署所需的环境变量（包括模型名、专用 APIM URL 和各资源 ID）
> - 注意 **RBAC 生效可能需要数分钟**

`setup.sh` 执行完成后，检查基础设施部署的状态：
1. 在资源组中，应看到新添加的为 Foundry BYO-AKS 的资源，包括：
- AKS 集群
- 独立的 Foundry 账户和项目
- Hosting Identity 和 Workload Identity
- 存储账号以及访问存储账号所需的private link

![module-02-faks-infra-deploy-resources](../../pic/module-02-faks-infra-deploy-resources.png)

2. 在APIM 中，新添加了 API。新的 API 与 module-01 中添加的 API，使用不同的 Base URL，并指向不同的后端 Foundry project：

![module-02-faks-infra-deploy-apim-api](../../pic/module-02-faks-infra-deploy-apim-api.png)

3. 同时为新的 API 添加了对应的 Backend：
![module-02-faks-infra-deploy-apim-backend](../../pic/module-02-faks-infra-deploy-apim-backend.png)

> [!tip]
> - 部署成功后，部署于 Foundry BYO-AKS 的 Agent 到模型的调用路径：Agent → `https://<apim-name>.azure-api.net/foundry-aks/openai/v1/responses` → 新 Foundry 项目 → 模型
> - API 策略沿用 module-01：验证租户签发者，然后 APIM 使用系统分配身份向 Foundry 认证。

## 部署智能体

基础设施预配完成后，即可独立部署托管智能体。

> [!tip]
> - 在执行 `azd deploy` 之前，通常需要先创建并选择 `azd` 环境、使用 `azd ai project add` 绑定 Foundry 项目，并设置相关 `azd` 环境变量，包括：
>   - `AZURE_SUBSCRIPTION_ID`
>   - `AZURE_RESOURCE_GROUP`
>   - `AZURE_LOCATION`
>   - `AKS_RESOURCE_ID`
>   - `HOSTING_IDENTITY_RESOURCE_ID`
>   - `WORKLOAD_IDENTITY_RESOURCE_ID`
>   - `STORAGE_ACCOUNT_RESOURCE_ID`
>   - `AZURE_CONTAINER_REGISTRY_RESOURCE_ID`
>   - `AZURE_CONTAINER_REGISTRY_ENDPOINT`
>   - `AI_MODEL_DEPLOYMENT_NAME`
>   - `APIM_GATEWAY_URL`
> - **在本次研讨会中，为了简化操作，上一步的 `setup.sh --apply` 已经帮助完成了这些 `azd` 环境与变量的设置**，无需再手动逐项配置。
> - 本模块在 [azure.yaml](azure.yaml) 中将 `MODEL_ROUTING` 固定为 `gateway`。Agent 必须通过 APIM 网关校验访问模型。

在 Linux 或 WSL 中进入本目录，依次执行以下步骤：

```bash
# 1. 可选：查看 setup.sh 已写入的 azd 环境变量，确认当前环境就绪
azd env get-values

# 2. 将共享源码 ../agent-src 复制到当前目录
# azure.ai.agents 不允许服务路径包含 '..'，因此 azure.yaml 指向本地 ./agent-src（已在 .gitignore 中忽略）
rm -rf ./agent-src
cp -r ../agent-src ./agent-src
rm -rf ./agent-src/__pycache__

# 3. 开启复用已有 ACR 的预览开关，并通过 azd 构建并部署托管智能体
# 注意：AZD_ALPHA_ENABLE_* 必须在当前 Shell 进程中导出，不能通过 azd env set 写入 .env
export AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true
azd deploy --no-prompt
```

> **提示：** 
> - RBAC 权限传播可能需要数分钟；若部署或随后调用智能体时遇到权限报错，请稍等片刻后重试 `AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt`。
> - 后续若修改了 `../agent-src` 中的 Agent 代码，只需重新执行本节的复制与部署命令即可，无需重跑 `setup.sh`。

## Azure 上的验证

部署完成后查看 `azd show`，然后将 AKS 凭据写入独立文件，避免覆盖常用 kubeconfig：

```bash
aks_id="$(azd env get-value AKS_RESOURCE_ID)"
aks_name="${aks_id##*/}"
resource_group="$(azd env get-value AZURE_RESOURCE_GROUP)"
subscription_id="$(azd env get-value AZURE_SUBSCRIPTION_ID)"

export KUBECONFIG="$PWD/.azure/foundry-aks-kubeconfig"
az aks get-credentials --subscription "$subscription_id" --resource-group "$resource_group" \
    --name "$aks_name" --file "$KUBECONFIG"
kubelogin convert-kubeconfig -l azurecli
kubectl get nodes -l agents.ai.azure.com/sandbox-node=true
kubectl get runtimeclass kata-vm-isolation
kubectl -n foundry-system get svc foundry-router -o yaml
kubectl -n foundry-system get pods
```

**要求：**
- 沙箱节点 Ready
- 存在 Kata runtime class
- Foundry 系统 Pod 健康且 router 已获得负载均衡 IP

> [!tip]
> `setup.sh` 已为当前部署者授予 AKS 上的 **Azure Kubernetes Service RBAC Cluster Admin** 角色；若使用其他操作者账号执行检查，需另行授予相应的 AKS Azure RBAC 角色。

### 查看 Agent 状态、诊断与调用测试

部署完成后，检查托管 Agent 状态并运行诊断：

```bash
# 查看托管 Agent 状态，确认 JSON 输出中包含 instance_identity.principal_id
azd ai agent show --output json

# 检查 Agent 就绪状态与诊断信息（诊断不会测试模型调用）
azd ai agent doctor
```

> [!important]
> **模型访问权限说明：** 
> - 本模块默认 `MODEL_ROUTING="gateway"`，Agent 通过 APIM（`/foundry-aks`）调用模型，由 APIM 系统分配身份向新 Foundry 账户认证，因此无需为 `instance_identity.principal_id` 单独分配模型角色。
> - 若改为直连 Foundry 模型而非经过 APIM，需按官方快速入门为 `instance_identity.principal_id` 授予模型所在 Foundry 账户上的 **Cognitive Services OpenAI User** 角色。

待 RBAC 生效且 `azd ai agent doctor` 无阻塞错误后，发起多轮会话测试并查看日志：

```bash
azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."
azd ai agent invoke "What test word did I ask you to remember?"

# 使用上一步返回的 session ID 查看系统与控制台日志
azd ai agent monitor --session-id "<session-id>" --type system --tail 100
azd ai agent monitor --session-id "<session-id>" --type console --tail 100
```

第二轮回复应包含 `ORCHID`，证明 Agent 已在 AKS 上运行且 Foundry 会话保留了上下文。同时检查 Agent 日志及 APIM 诊断，确认请求经过 `/foundry-aks` 并到达新项目；仅凭资源部署成功无法证明调用链正常。

## 清理资源

本地检查（不创建 Azure 资源）：

```bash
az bicep build --file ./resources.bicep --stdout > /dev/null
az bicep build --file ./hosting-permissions.bicep --stdout > /dev/null
az bicep build --file ./foundry.bicep --stdout > /dev/null
az bicep build --file ./foundry-project.bicep --stdout > /dev/null
az bicep build --file ./apim-gateway.bicep --stdout > /dev/null
```

Linux Bash 检查（使用模拟 Azure 命令，不实际部署）：

```bash
bash -n ./setup.sh ./provision_aks.sh ./cleanup.sh
python3 -m unittest discover -s tests -p 'test_module02_foundry_aks.py'
```
> [!important]
> 资源组和共享资源还供其他模块使用：不要将它们作为本模块清理对象。

`cleanup.sh` 仅清理本模块的专用资源，同时保留 module-01 共享资源。清理的本模块专用资源包括：
- 删除并永久 purge Foundry 账户 `foundry-aks-<SN>`
- 移除专用 APIM API/backend
- 删除 AKS 集群 `aks-foundry-aks-<SN>`
- 删除专用 UAMI `id-foundry-aks-hosting-<SN>` / `id-foundry-aks-snapshots-<SN>`
- 删除 Private Endpoint `pe-stfaks<SN>-blob` 及专用快照存储 `stfaks<SN>`：

```bash
# 仅预览解析出的资源名称，不执行删除。
bash ./cleanup.sh

# 执行删除，并永久 purge Foundry 账户（不可恢复）。
bash ./cleanup.sh --apply
```

## 本模块中的文件

| 文件 | 说明 |
| --- | --- |
| `setup.sh` | Linux / WSL 一键基础设施部署与 `azd` 环境配置脚本（校验 module-01 资源、部署 Bicep、调用 `provision_aks.sh`、授予 RBAC 并写入 `azd` 变量） |
| `provision_aks.sh` | Linux / WSL 下创建或复用 AKS 集群与 Azure Linux `KataVmIsolation` 沙箱节点池的脚本 |
| `cleanup.sh` | 仅清理本模块专用资源（含永久 purge Foundry 账户）的脚本，保留 module-01 共享资源 |
| `resources.bicep` | 复用 module-01 共享 VNet、集群 UAMI、ACR 与 DNS，并创建托管/快照 UAMI、专用快照存储及 Blob Private Endpoint |
| `hosting-permissions.bicep` | 在 Foundry 接入前为托管 UAMI、快照 UAMI 和 AKS kubelet 授予所需的 AKS、存储与 ACR RBAC 角色 |
| `foundry.bicep` | 创建带不可变 AKS 托管配置（`ManagedCluster`）的独立 Foundry 账户 `foundry-aks-<SN>` |
| `foundry-project.bicep` | 创建 `gpt-5.4-mini` 模型部署、`agent-project` 项目、项目身份的 ACR 权限及项目 ACR 连接 |
| `apim-gateway.bicep` | 在共享 APIM 上新增独立 `/foundry-aks` API 与后端，并为 APIM 系统分配身份授予新 Foundry 账户的推理角色 |
| `azure.yaml` | `azd` 托管智能体清单，定义 `foundry-agent-on-aks` 服务、`gateway` 模型路由与容器资源配置 |

---

[⬆ 返回模块 2 主页](../README_CN.md)


