# 模块 2 - 方案 2：Foundry 托管智能体（托管于 AKS）

[中文](README_CN.md) | [English](README.md)

复用 module-01 的共享资源和 `../agent-src` 中的 Agent 源码，创建 Foundry BYO-AKS 环境。Foundry 账户和项目独立于 module-01 的账户与项目。

> **预览 / 费用：** 自有 AKS 托管 Foundry Agent 目前为预览功能。使用 `--apply` 或 `APPLY=true` 会创建收费资源、模型部署和 Agent。

## 架构与默认值

| 组件 | 配置 |
| --- | --- |
| 资源组 | module-01 的已有资源组 `rg-agenthost-workshop` |
| 区域 | 默认 `westus3`；必须与共享 VNet 和 AKS 一致 |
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

资源名称统一采用 module-01 的 `deploymentSN`（`<SN>`）后缀（`aks-foundry-aks-<SN>`、`foundry-aks-<SN>`、`id-foundry-aks-hosting-<SN>`、`id-foundry-aks-snapshots-<SN>`、`stfaks<SN>`、`pe-stfaks<SN>-blob`），与研讨会其他模块保持一致。AKS 还会创建独立的节点资源组。重复运行时保持订阅、资源组、区域和 azd 环境不变。脚本会复用本模块的集群与沙箱池，并验证关键设置，但不会升级已有节点池。不要指向其他用途的资源，也不要挪用已有 azd 环境。版本和 VM 默认值遵循当前 Foundry 先决条件；仍须确认区域 SKU 容量、配额和预览访问权限。

### 身份边界

| 身份 | 角色 / 范围 |
| --- | --- |
| AKS 控制平面 UAMI | 复用 module-01 UAMI；在 `foundry-aks-subnet` 上获得 Network Contributor |
| 托管管理 UAMI | AKS 上的 Reader、Kubernetes Extension Contributor；快照工作负载 UAMI 上的 Managed Identity Federated Identity Credential Contributor |
| 快照工作负载 UAMI | 快照存储账户上的 Storage Blob Data Contributor |
| AKS kubelet 身份 | 共享 ACR 上的 AcrPull |
| 项目身份 | 共享 ACR 上的 AcrPull |
| 部署者 | 项目上的 Foundry Project Manager；ACR 上的 AcrPush 和 Container Registry Tasks Contributor |
| Agent 实例身份 | 向 APIM 发送 Entra 令牌；本脚本不为其分配账户级模型角色 |
| APIM 系统分配身份 | 新 Foundry 账户上的 Cognitive Services OpenAI User 和 Foundry User |

Foundry 安装并维护扩展与联合身份凭据。不要手动创建快照服务账户，也不要修改 Foundry 管理的 Kubernetes 资源。快照身份**不是**业务应用或 Agent 身份。

## 先决条件

- Linux/WSL Bash 4+ 与 `jq` 1.6+；Azure CLI **2.80.0+**、Azure Developer CLI **1.41.0+**、Git；通过 `az bicep` 使用 Bicep。Windows 上的 PowerShell 7 入口通过 WSL 执行同一 Bash 脚本；请在 WSL 内安装工具并登录。
- 部署后检查需要 `kubectl` 和 Azure `kubelogin`。
- 订阅级 **Owner**，或 **Contributor + Role Based Access Control Administrator**，并具有注册资源提供程序的权限。
- 已在目标订阅和资源组部署 module-01，保留原始 `deploymentSN` 标签并使用默认资源名称。本模块复用其 VNet、UAMI、ACR、Blob DNS 区域和 APIM。
- AKS 与 Foundry 必须在**同一订阅、同一区域**，快照存储也必须在同一订阅。
- 两个节点池所需的区域 VM 配额，以及 `gpt-5.4-mini` GlobalStandard capacity 50 的模型配额。确认所选区域支持该 Kubernetes 版本和模型。
- `az` 和 `azd` 使用同一 Entra 租户中的同一身份登录；脚本会为 Azure CLI 显式选择指定订阅。服务主体登录时设置 `AZURE_DEPLOYER_OBJECT_ID` 和 `AZURE_DEPLOYER_PRINCIPAL_TYPE=ServicePrincipal`。

如果已有 module-01 部署缺少 `foundry-aks-subnet`，先检查 VNet，确认 `10.40.4.0/22` 与现有子网或其他网络不重叠，再仅添加缺失子网：

```bash
RESOURCE_GROUP='rg-agenthost-workshop'
SN="$(az group show --name "$RESOURCE_GROUP" --query tags.deploymentSN --output tsv)"
az network vnet subnet list --resource-group "$RESOURCE_GROUP" --vnet-name "sboxvnet-$SN" --output table
az network vnet subnet create \
    --resource-group "$RESOURCE_GROUP" \
    --vnet-name "sboxvnet-$SN" \
    --name foundry-aks-subnet \
    --address-prefixes 10.40.4.0/22
```

新部署的 module-01 已包含此子网。不要重建共享 VNet 或资源组。

在 Linux/WSL Bash 中执行一次：

```bash
az login
azd auth login
az extension add --name aks-preview --upgrade
azd extension install microsoft.foundry --source azd
azd extension install azure.ai.agents
az extension show --name aks-preview --output table
azd extension list
```

脚本在部署前注册资源提供程序，包括 `Microsoft.KubernetesConfiguration`。本模块采用 GA 的 `KataVmIsolation` 运行时，**不需要额外注册 AKS 预览 feature**。`KataVMIsolationV2Preview` 仅用于可选的 v2 运行时，本模块不启用、也不依赖它。不要照搬旧版沙箱教程中已经过时的预览开关。

## 部署

在 Linux 或 WSL 中进入本目录，运行以下命令。

[setup.sh](setup.sh) 采用 **显式输入参数 > 环境变量 > 内置默认值**。环境变量未设置或为空时使用下表默认值。订阅 ID 默认自动使用当前 Azure CLI 订阅（通过 `az account show` 获取），无需手动设置 `AZURE_SUBSCRIPTION_ID`，如需切换目标订阅再通过 `--subscription-id` 覆盖。这里指进程环境变量，不会自动从 azd 的 `.env` 文件加载参数。

| Bash 选项 | 环境变量 | 默认值 |
| --- | --- | --- |
| `--subscription-id` | `AZURE_SUBSCRIPTION_ID` | 当前 Azure CLI 订阅 |
| `--resource-group` | `AZURE_RESOURCE_GROUP` | `rg-agenthost-workshop` |
| `--location` | `AZURE_LOCATION` | `westus3` |
| `--kubernetes-version` | `KUBERNETES_VERSION` | `1.36.3` |
| `--system-node-vm-size` | `SYSTEM_NODE_VM_SIZE` | `Standard_D4ds_v7` |
| `--sandbox-node-vm-size` | `SANDBOX_NODE_VM_SIZE` | `Standard_D8ds_v7` |
| `--environment-name` | `AZURE_ENV_NAME` | `foundry-on-aks` |
| `--apply` / `--no-apply` | `APPLY` | `false` |

`APPLY` 接受 `true` 或 `false`（不区分大小写）。即使 `APPLY=true`，显式传入 `--no-apply` 仍会强制仅预览。没有传入部署开关、也没有设置相应环境变量时，脚本只显示解析后的配置，不调用 Azure。

脚本会创建或选择 azd 环境、绑定新项目，并在部署前设置模型名和专用 APIM URL。本模块在 YAML 中将 `MODEL_ROUTING` 固定为 `gateway`。

```bash
# 仅预览，不调用 Azure。
bash ./setup.sh

export AZURE_RESOURCE_GROUP='rg-agenthost-workshop'
export AZURE_LOCATION='westus3'
bash ./setup.sh --apply

# 显式输入参数优先于已导出的环境变量。
bash ./setup.sh --no-apply --location westus3
bash ./setup.sh --help
```

也支持完全通过环境变量配置：

```bash
APPLY=true bash ./setup.sh
```

可覆盖的参数：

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

Windows PowerShell 用户仍可使用 [setup.ps1](setup.ps1)，它会在 WSL 中调用 Bash（默认自动使用当前 Azure CLI 订阅）；例如 `.\setup.ps1 -Apply`。

执行顺序：

1. 检查 module-01 资源组、标签、VNet、子网和区域，注册资源提供程序。
2. 部署 [resources.bicep](resources.bicep)：复用共享 VNet、集群 UAMI、ACR 和 DNS；新建托管与快照 UAMI、专用快照存储、Blob Private Endpoint，并授予子网范围的网络权限。
3. 调用 [provision_aks.sh](provision_aks.sh)，传入 `foundry-aks-subnet` 和共享 UAMI，创建 AKS 和沙箱池；重复运行时复用本模块已有集群 / 节点池。要求状态为 `Succeeded`，具备托管标签、身份联合、网络策略，以及不低于 `AKSAzureLinux-V3katagen2-202608.14.0` 的 Azure Linux Kata 节点镜像。
4. 在 Foundry 接入前部署 [hosting-permissions.bicep](hosting-permissions.bicep)。
5. 部署 [foundry.bicep](foundry.bicep)，创建带不可变 AKS hosting 配置的账户。若同名账户未成功或配置不一致，脚本停止；配置一致时不会重新部署账户。再部署 [foundry-project.bicep](foundry-project.bicep)，创建模型、项目、项目身份的 ACR 权限和项目 ACR connection。
6. 部署 [apim-gateway.bicep](apim-gateway.bicep)，新增独立 API/backend，并为共享 APIM 的系统身份授予新账户的推理角色。
7. 为部署者授权，创建或选择 azd 环境，绑定项目，设置网关 URL 和模型，然后运行 `azd deploy --no-prompt`。RBAC 生效可能需要数分钟。

请求路径为 Agent → `https://<apim-name>.azure-api.net/foundry-aks/openai/v1/responses` → 新 Foundry 项目 → 模型。API 策略沿用 module-01：验证租户签发者，然后 APIM 使用系统分配身份向 Foundry 认证。**该策略未限制 JWT audience 或调用者身份**，生产环境应收紧验证。它独立于 `../ai-gateway-inbound-policy.xml` 中可选的原生 AI Gateway 策略。

原生命令失败会终止脚本。若 RBAC 传播延迟导致接入失败，等待后使用相同参数重试；不要以删除资源或更换身份来绕过问题。本地 azd 状态保存在已忽略的 `.azure/` 中。

## 绑定目标 Foundry 项目与部署 Agent

运行 `setup.sh --apply` 时，脚本会自动完成以下 `azd` 绑定、环境变量配置与部署步骤。如果你是先单独安装好了 AKS、Foundry 账户/项目、模型和 APIM API（例如通过 Azure 门户或分步 Bicep 部署），或者需要重新配置并单独部署 Agent，请在本目录按以下顺序执行。

### 1. 设置目标 Foundry 账户与项目

先创建或选择用于本模块的 `azd` 环境，然后将工作区绑定到已连接 AKS 的目标 Foundry 账户下的项目（参考 [Provision Foundry and connect it to AKS](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks?tabs=portal#provision-foundry-and-connect-it-to-aks)）：

```bash
export SUBSCRIPTION_ID=$(az account show --query id --output tsv 2>/dev/null | tr -d '\r\n')
# 首次运行时创建新环境；已有环境时改用 azd env select foundry-on-aks
azd env new foundry-on-aks \
    --subscription "$SUBSCRIPTION_ID" \
    --location "$AZURE_LOCATION"

azd ai project add --project-id "<foundry-project-resource-id>"
```

`<foundry-project-resource-id>` 的格式为：

```text
/subscriptions/<subscription-id>/resourceGroups/<resource-group>/providers/Microsoft.CognitiveServices/accounts/foundry-aks-<SN>/projects/agent-project
```

> 本目录的 [azure.yaml](azure.yaml) 中 `services.ai-project` 已不包含 `agentHosting` 块，因为 AKS 托管连接已在创建 Foundry 账户时配置完成。

### 2. 配置 Agent 所需的 azd 环境变量

在运行 `azd deploy` 之前，必须通过 `azd env set` 设置 [azure.yaml](azure.yaml) 引用的两个环境变量：

- `AI_MODEL_DEPLOYMENT_NAME`：在目标 Foundry 账户中部署模型时的部署名（本模块默认为 `gpt-5.4-mini`）。
- `APIM_GATEWAY_URL`：在 APIM 中为本模块新添加的 API 的 endpoint（本模块为 `https://<apim-name>.azure-api.net/foundry-aks`，默认即 `https://apim-agenthost-<SN>.azure-api.net/foundry-aks`）。

```bash
azd env set AI_MODEL_DEPLOYMENT_NAME "<model-deployment-name>"
azd env set APIM_GATEWAY_URL "https://<apim-name>.azure-api.net/foundry-aks"
```

### 3. 部署并测试托管 Agent

完成目标项目绑定和环境变量设置后，构建并部署托管 Agent，然后检查状态并调用验证（参考 [Deploy and test the sample agent on Foundry](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks?tabs=azd#deploy-and-test-the-sample-agent-on-foundry)）：

```bash
# 构建镜像并部署托管 Agent
azd deploy

# 查看托管 Agent 状态，确认 JSON 输出中包含 instance_identity.principal_id
azd ai agent show --output json

# 检查 Agent 就绪状态与诊断信息（诊断不会测试模型调用）
azd ai agent doctor
```

> **模型访问权限说明：** 本模块默认 `MODEL_ROUTING="gateway"`，Agent 通过 APIM（`/foundry-aks`）调用模型，由 APIM 系统分配身份向新 Foundry 账户认证，因此无需为 `instance_identity.principal_id` 单独分配模型角色。若你改为直连 Foundry 模型而非经过 APIM，请按官方快速入门为 `instance_identity.principal_id` 授予模型所在 Foundry 账户上的 **Cognitive Services OpenAI User** 角色。

待 RBAC 生效且 `azd ai agent doctor` 无阻塞错误后，发起多轮会话测试并查看日志：

```bash
azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."
azd ai agent invoke "What test word did I ask you to remember?"

# 使用上一步返回的 session ID 查看系统与控制台日志
azd ai agent monitor --session-id "<session-id>" --type system --tail 100
azd ai agent monitor --session-id "<session-id>" --type console --tail 100
```

第二轮回复应包含 `ORCHID`，证明 Agent 已在 AKS 上运行且 Foundry 会话保留了上下文。

## 网络边界

**本方案不是 Foundry 端到端全私网部署。** 快照访问仅走私网，但 Foundry API、Foundry router 负载均衡器、AKS API 和 ACR 使用公网终结点。此基线不配置 Foundry VNet 注入、ACR Private Link、自定义 NSG、防火墙或默认拒绝出站策略。

- AKS 通过 Blob 专用 DNS 解析并使用 Private Link 访问存储，刻意不依赖存储 trusted-services bypass。
- 公网 Foundry router 需要允许 `AzureMachineLearning` 或区域服务标记来源的 TCP 443；East US 2 / Sweden Central 改用 `AzureCloud`。检查 router 的 `service.beta.kubernetes.io/azure-allowed-service-tags` 注解，不要在其前方放置终止 TLS 的代理。
- 必须保留 AKS 标准出站连接。若增加防火墙，须放行 AKS 必需目标、Kubernetes 扩展终结点、MCR、共享 ACR、APIM、Entra、区域系统日志存储、Application Insights 和实际使用的 Foundry / 模型 / 工具终结点。区域系统日志存储终结点见下方官方网络文档。
- 不得阻断子网内部通信、Azure DNS `168.63.129.16` 或 IMDS `169.254.169.254`。不要对 AKS 控制平面、MCR 和 Entra 登录终结点实施 TLS 检查。
- 后续若需私网入站，必须在**创建账户时**配置委派给 `Microsoft.App/environments` 的 `/27` 或更大子网以及 Foundry 网络注入。仅添加存储 Private Link 无法实现这一点；先检查官方区域网络限制。

## Azure 上的验证

基础设施部署成功不代表 Agent 已能调用模型。部署完成后查看 `azd show`，然后将 AKS 凭据写入独立文件，避免覆盖常用 kubeconfig：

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

要求沙箱节点 Ready、存在 Kata runtime class、Foundry 系统 Pod 健康且 router 已获得负载均衡 IP。执行这些检查可能需要另行授予操作者 AKS Azure RBAC 读取 / 管理角色；接入权限不会自动赋予 Kubernetes 访问权限。

在连接到 VNet 的主机上，确认 `<storage-name>.blob.core.windows.net` 解析到 Blob 终结点的私有 IP，并在 Azure 检查专用终结点连接已批准、DNS 区域组正确。不要通过开启存储公网访问绕过 DNS 或路由故障。

等待 RBAC 生效后，可执行 `azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."`。检查 Agent 日志及 APIM 诊断，确认请求经过 `/foundry-aks` 并到达新项目；仅凭资源部署成功无法证明调用链正常。

## 费用与清理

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

AKS、两个 VM 节点池、负载均衡器、快照存储、Private Endpoint、共享 ACR/APIM 和模型使用都会产生费用。请遵循组织批准的删除流程。仅运行 `azd down` **不会**清理 azd 之外创建的资源。资源组和共享资源还供其他模块使用：不要将它们作为本模块清理对象。

如需仅清理本模块专用资源（删除并永久 purge Foundry 账户 `foundry-aks-<SN>`、移除专用 APIM API/backend、删除 AKS 集群 `aks-foundry-aks-<SN>`、删除专用 UAMI `id-foundry-aks-hosting-<SN>` / `id-foundry-aks-snapshots-<SN>`、删除 Private Endpoint `pe-stfaks<SN>-blob` 及专用快照存储 `stfaks<SN>`），同时保留 module-01 共享资源：

```bash
# 仅预览解析出的资源名称，不执行删除。
bash ./cleanup.sh

# 执行删除，并永久 purge Foundry 账户（不可恢复）。
bash ./cleanup.sh --apply
```

## 官方参考

- [BYO-AKS 快速入门](https://learn.microsoft.com/en-us/azure/foundry/agents/quickstarts/quickstart-hosted-agent-own-aks?tabs=azd)
- [手动准备托管配套资源](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/manually-prepare-hosted-agent-own-aks-resources?tabs=powershell)
- [先决条件、版本与身份](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/hosted-agent-own-aks-prerequisites)
- [网络与防火墙规则](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/byo-aks-network-and-firewall-rules)
- [功能可用性与区域限制](https://learn.microsoft.com/en-us/azure/foundry/agents/concepts/hosted-agent-own-aks-feature-availability)
- [AKS Pod 沙箱与可选 v2 feature 注册](https://learn.microsoft.com/en-us/azure/aks/use-pod-sandboxing)
- [Azure CNI Overlay](https://learn.microsoft.com/en-us/azure/aks/azure-cni-overlay)
- [AKS Workload Identity / OIDC](https://learn.microsoft.com/en-us/azure/aks/workload-identity-deploy-cluster)
- [AKS 托管 Entra 集成](https://learn.microsoft.com/en-us/azure/aks/enable-authentication-microsoft-entra-id)
- [ACR 复用与构建权限](https://learn.microsoft.com/en-us/azure/foundry/agents/how-to/deploy-hosted-agent-private-azure-container-registry)
- [存储专用终结点](https://learn.microsoft.com/en-us/azure/storage/common/storage-private-endpoints)
