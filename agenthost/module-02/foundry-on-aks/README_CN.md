# 模块 2 - 方案 2：Foundry 托管智能体（托管于 AKS，30 分钟）

> 🌐 语言 / Language: [English](README.md) | **中文**

[⬆ 返回模块 2 主页](../README_CN.md)

## 概述

本指南练习如何在**用户管理的 Azure Kubernetes Service (AKS)** 上运行 **Microsoft Foundry 托管智能体（BYO-AKS）**。智能体运行在专用的 Azure Linux `KataVmIsolation` 微型 VM 沙箱节点池中，而智能体的版本、终结点、身份与生命周期仍由 Microsoft Foundry 统一管理。

资源使用说明：
- 复用 module-01 的共享资源（VNet/subnet、UAMI、ACR、Blob 专用 DNS 区域与 APIM）
- 创建本模块独立的Foundry 账户和项目、AKS 集群、存储账号，及所需的托管标识、私有访问链接等
- 复用 module-02 的 Agent 源代码（`../agent-src` 中的 Agent 源码）

> [!note]
> **预览：** 自有 AKS 托管 Foundry Agent 目前为预览功能。
> - 本模块采用 GA 的 `KataVmIsolation` 运行时，**不需要额外注册 AKS 预览 feature**。
> - `KataVMIsolationV2Preview` 仅用于可选的 v2 运行时，本模块不启用、也不依赖它。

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
<details>
<summary>需要更多参数输入，请展开查看 <code>setup.sh</code> 的完整参数输入说明</summary>

[setup.sh](setup.sh) 采用 **显式输入参数 > 环境变量 > 内置默认值**。例如：
1. 显式输入参数优先于环境变量，例如：
```bash
bash ./setup.sh --no-apply --location eastus2
bash ./setup.sh --help
```
完整的可覆盖的参数如下：

```bash
bash ./setup.sh --apply \
    --subscription-id '<subscription-id>' \
    --resource-group 'rg-agenthost-workshop' \
    --location 'eastus2' \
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

</details>

> [!tip]
> `setup.sh` 完整成功运行需要大约 **25 分钟**，它完成以下部署动作：
> - 复用 module-01 中创建的 VNET 和用于 BYO-AKS 节点的子网，创建 AKS，并为当前部署者授予 AKS 上的 Azure Kubernetes Service RBAC Cluster Admin 角色
> - 部署本模块独立使用的 Foundry 账户、项目、模型部署，并在 BYO-AKS 中安装 Foundry Agent 运行时组件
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

## 验证基础设施

将 AKS 凭据写入独立文件，避免覆盖常用 kubeconfig：

```bash
aks_id="$(azd env get-value AKS_RESOURCE_ID)"
aks_name="${aks_id##*/}"
resource_group="$(azd env get-value AZURE_RESOURCE_GROUP)"
subscription_id="$(azd env get-value AZURE_SUBSCRIPTION_ID)"

export KUBECONFIG="$PWD/.azure/foundry-aks-kubeconfig"
az aks get-credentials --subscription "$subscription_id" --resource-group "$resource_group" \
    --name "$aks_name" --file "$KUBECONFIG"
kubelogin convert-kubeconfig -l azurecli
```

- 检查节点：
```bash
kubectl get nodes -l agents.ai.azure.com/sandbox-node=true
```
类似输出：
```text
NAME                              STATUS   ROLES    AGE   VERSION
aks-sandbox-72039573-vmss000001   Ready    <none>   97m   v1.36.3
```
> [!tip]
> **要求**： 沙箱节点 Ready
---
- 检查 `kata-vm-isolation` runtimeclass：
```bash
kubectl get runtimeclass kata-vm-isolation
```
类似输出：
```text
NAME                HANDLER   AGE
kata-vm-isolation   kata      17h
```
> [!tip]
> **要求**：存在 Kata runtime class
---
- 检查 `foundry-system` 命名空间中 Pod 的运行状态：
```bash
kubectl -n foundry-system get pods
```
类似输出：
```text
NAME                                            READY   STATUS    RESTARTS   AGE
foundry-activity-service-f979687b4-hnbqf        1/1     Running   0          11h
foundry-certificate-manager-bb95c9cd9-dsb8g     1/1     Running   0          11h
foundry-certificate-manager-bb95c9cd9-t46p9     1/1     Running   0          11h
foundry-controller-56dfbd7b64-drx8v             1/1     Running   0          96m
foundry-controller-56dfbd7b64-k92rv             1/1     Running   0          96m
foundry-egress-proxy-hn9fv                      1/1     Running   0          96m
foundry-identity-proxy-cb9c6458c-4ttd6          1/1     Running   0          11h
foundry-identity-proxy-cb9c6458c-6ch4g          1/1     Running   0          11h
foundry-node-agent-srq64                        2/2     Running   0          96m
foundry-router-84d6487d69-gkf7v                 1/1     Running   0          11h
foundry-router-84d6487d69-q872r                 1/1     Running   0          11h
foundry-router-84d6487d69-szp6f                 1/1     Running   0          11h
foundry-system-log-collector-vxg2r              1/1     Running   0          9m43s
foundry-telemetry-controller-557b99476c-5zsrf   1/1     Running   0          11h
foundry-telemetry-controller-557b99476c-tct7t   1/1     Running   0          11h
foundry-user-telemetry-cx5nr                    1/1     Running   0          9m47s
```
> [!tip]
> **要求**：Foundry 系统 Pod 健康
---
- 检查 `foundry-router` 服务：
```bash
kubectl -n foundry-system get svc foundry-router -o yaml
```
应看到类似输出：
```text
apiVersion: v1
kind: Service
metadata:
  annotations:
    meta.helm.sh/release-name: foundry-hosted-agents-93b164bb5b1b
    meta.helm.sh/release-namespace: foundry-system
    service.beta.kubernetes.io/azure-allowed-service-tags: AzureCloud
  creationTimestamp: "2026-12-29T10:21:33Z"
  finalizers:
  - service.kubernetes.io/load-balancer-cleanup
  labels:
    app.kubernetes.io/component: router
    app.kubernetes.io/instance: foundry-hosted-agents-93b164bb5b1b
    app.kubernetes.io/managed-by: Helm
    app.kubernetes.io/name: foundry-hosted-agents
    app.kubernetes.io/part-of: foundry-hosted-agents
    helm.sh/chart: foundry-hosted-agents-0.5.5
  name: foundry-router
  namespace: foundry-system
  resourceVersion: "4745"
  uid: 96795ea3-5e43-4e55-8985-79dc31ecacba
spec:
  allocateLoadBalancerNodePorts: true
  clusterIP: 10.81.89.113
  clusterIPs:
  - 10.81.89.113
  externalTrafficPolicy: Local
  healthCheckNodePort: 31258
  internalTrafficPolicy: Cluster
  ipFamilies:
  - IPv4
  ipFamilyPolicy: SingleStack
  ports:
  - name: https
    nodePort: 32346
    port: 443
    protocol: TCP
    targetPort: https
  selector:
    app.kubernetes.io/component: router
    app.kubernetes.io/instance: foundry-hosted-agents-93b164bb5b1b
    app.kubernetes.io/name: foundry-hosted-agents
  sessionAffinity: None
  type: LoadBalancer
status:
  loadBalancer:
    ingress:
    - ip: 20.94.113.79
      ipMode: VIP
```
> [!tip]
> **要求**：foundry-router 已获得负载均衡 IP
---
> [!tip]
> `setup.sh` 已为当前部署者授予 AKS 上的 **Azure Kubernetes Service RBAC Cluster Admin** 角色；若使用其他操作者账号执行检查，需另行授予相应的 AKS Azure RBAC 角色。

## 部署 Agent

基础设施预配与验证完成后，即可独立部署托管智能体。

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
# azure.ai.agents 不允许服务路径包含 '..'，因此 azure.yaml 指向本地 ./agent-src，在部署 Agent 时，把共享源码从 ../agent-src 拷贝到 ./agent-src
rm -rf ./agent-src
cp -r ../agent-src ./agent-src
rm -rf ./agent-src/__pycache__

# 3. 开启复用已有 ACR 的预览开关，并通过 azd 构建并部署托管智能体
# 注意：AZD_ALPHA_ENABLE_* 必须在当前 Shell 进程中导出，不能通过 azd env set 写入 .env
export AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true
azd deploy --no-prompt
```

> [!tip]
> - RBAC 权限传播可能需要数分钟；若部署或随后调用智能体时遇到权限报错，请稍等片刻后重试 `AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt`。
> - 后续若修改了 `../agent-src` 中的 Agent 代码，只需重新执行本节的复制与部署命令即可，无需重跑 `setup.sh`。

<details>
<summary><span style="color: #cf222e; font-weight: 600;">🔴 常见部署报错与排查方法（403 / 404 / 409）</span></summary>

| 报错情况 | 典型现象 | 常见原因 | 根治 / 处理方法 |
| --- | --- | --- | --- |
| **RBAC 传播延迟** | 部署或首次调用 Agent 时报 `403 Forbidden` 或权限不足 | 新建托管身份及 ACR / Foundry RBAC 角色分配在 Azure 中传播通常需要 1–3 分钟 | 等待数分钟后重新执行 `AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt` |
| **子域名未就绪或 `.azure/` 残留旧绑定** | `RESPONSE 404: ResourceNotFound — Subdomain does not map to a resource.` | 1) 刚新建或同名 purge 后重建 `foundry-aks-<SN>`，Azure 前端网关自定义子域名路由尚未传播完成；<br>2) 本地 `.azure/` 仍指向已删除的旧 `<SN>` 账户 | 运行 `az cognitiveservices account list -g rg-agenthost-workshop -o table` 核对账户是否存在：<br>- 若存在且状态为 `Succeeded`，等待 1–2 分钟后重试 `azd deploy --no-prompt`；<br>- 若已更换 `<SN>` 或账户不存在，先执行 `rm -rf ./.azure` 并重跑 `bash ./setup.sh --apply`，再执行部署 |
| **项目工作区身份变更冲突** | 多次重试仍报 `RESPONSE 409: conflict — The project workspace identity changed during version creation. Read the current agent and retry.` | 前一次部署失败或同名重建 Foundry 项目后，项目中残留了状态异常或绑定旧 workspace identity 的 `foundry-agent-on-aks` 记录，导致后续创建新版本持续冲突 | 进入 Foundry Portal 的 **`agent-project -> Build -> Agents`**，**删除该状态异常的 `foundry-agent-on-aks`**，然后重新执行 `AZD_ALPHA_ENABLE_FOUNDRY_ACR_REUSE=true azd deploy --no-prompt` |

</details>

## 验证 Agent
部署完成后，检查托管 Agent 运行状态：

- 查看 Agent 状态、诊断与调用测试
```bash
# 查看托管 Agent 状态，确认 JSON 输出中包含 instance_identity.principal_id
azd ai agent show --output json
```
得到类似输出：
```text
{
  "object": "agent.version",
  "id": "foundry-agent-on-aks:1",
  "name": "foundry-agent-on-aks",
  "version": "1",
  "description": "A basic Agent Framework agent hosted by Foundry.",
  "metadata": {
    "enableVnextExperience": "true",
    "tags": "[\"Agent Framework\",\"Foundry Agent Hosting On AKS\",\"Azure AI AgentServer\",\"Responses Protocol\",\"Streaming\"]"
  },
  "created_at": 1798600150,
  "definition": {
    "container_configuration": {
      "image": "acragenthost17fcbb.azurecr.io/foundry-agent-on-aks/foundry-agent-on-aks-foundry-on-aks:azd-deploy-1798600060"
    },
    "container_protocol_versions": [],
    "cpu": "0.5",
    "environment_variables": {
      "AI_MODEL_DEPLOYMENT_NAME": "gpt-5.4-mini",
      "APIM_GATEWAY_URL": "https://apim-agenthost-17fcbb.azure-api.net/foundry-aks",
      "MODEL_ROUTING": "gateway",
      "PYTHONNOUSERSITE": "1"
    },
    "kind": "hosted",
    "memory": "1Gi",
    "protocol_versions": [
      {
        "protocol": "responses",
        "version": "2.0.0"
      }
    ]
  },
  "status": "active",
  "instance_identity": {
    "principal_id": "cecdca0e-9744-4015-a4bf-147192bf512e",
    "client_id": "cecdca0e-9744-4015-a4bf-147192bf512e"
  },
  "blueprint": {
    "principal_id": "6dfaade6-7294-40be-8230-5bc2998da24e",
    "client_id": "ecc0960f-fa88-4660-8619-306ea644c91d"
  },
  "blueprint_reference": {
    "type": "ManagedAgentIdentityBlueprint",
    "blueprint_id": "foundry-agent-on-aks-b5447"
  },
  "agent_guid": "b5447d5f-753c-401d-8d35-95710c0ee849",
  "playground_url": "https://ai.azure.com/nextgen/r/Yk5jghsjSqKzNA9G7FAOzA,rg-agenthost-workshop,,foundry-aks-17fcbb,agent-project/build/agents/foundry-agent-on-aks/build?version=1",
  "agent_endpoints": {
    "responses": "https://foundry-aks-17fcbb.services.ai.azure.com/api/projects/agent-project/agents/foundry-agent-on-aks/endpoint/protocols/openai/responses?api-version=v1"
  }
}
```
> [!tip]
> 确认 JSON 输出中包含 **instance_identity.principal_id**

> [!important]
> **模型访问权限说明：** 
> - 本模块默认 `MODEL_ROUTING="gateway"`，Agent 通过 APIM（`/foundry-aks`）调用模型，由 APIM 系统分配身份向新 Foundry 账户认证，因此无需为 `instance_identity.principal_id` 单独分配模型角色。
> - 若改为直连 Foundry project endpoint，而非经过 APIM，需按官方快速入门为 `instance_identity.principal_id` 授予模型所在 Foundry 账户上的 **Cognitive Services OpenAI User** 角色。

---

- 检查 Agent 就绪状态与诊断信息（诊断不会测试模型调用）:
```bash
azd ai agent doctor
```
---
- 验证 Agent 运行

确保 `azd ai agent doctor` 无阻塞错误后，发起多轮会话测试并查看日志：

```bash
azd ai agent invoke --new-session "Remember the test word ORCHID. Reply with a brief acknowledgment."
azd ai agent invoke "What test word did I ask you to remember?"
```
类似输出：
```text
Agent:        foundry-agent-on-aks (remote)
Message:      "Remember the test word ORCHID. Reply with a brief acknowledgment."
Session:      (new -- server will assign)
Conversation: conv_03f952ce02c10c7200BqRaJ1EgMTjcFA3mOKsCzrvRZjGz1QdD

Session:      49ace25b78affadeda3c8e7afe4e43555e2971d4df8fc40be5f7c7aa6bbfb41 (assigned by server)
Trace ID:     7b43ec3febffcbd0d3bd124d2073519b
Response:     caresp_03f952ce02c10c7200VdnHlvcQh5EanYu50l29qyPgwYdrnjgG
[foundry-agent-on-aks] Got it — ORCHID.

Client elapsed: 12.503s
Platform latency (cold): response headers 10104 ms
  preprocess 134 ms | infra 8566 ms | readiness 20 ms | container 1384 ms

Next:
......

Agent:        foundry-agent-on-aks (remote)
Message:      "What test word did I ask you to remember?"
Session:      49ace25b78affadeda3c8e7afe4e43555e2971d4df8fc40be5f7c7aa6bbfb41
Conversation: conv_03f952ce02c10c7200BqRaJ1EgMTjcFA3mOKsCzrvRZjGz1QdD

Trace ID:     8ce51fa735618eb5f893c096f5b157f2
Response:     caresp_03f952ce02c10c7200rD3E5bcpHwAfLAyNWWdwy3UNubLf7xFp
[foundry-agent-on-aks] ORCHID

Client elapsed: 2.116s
Platform latency (warm): response headers 327 ms
  preprocess 115 ms | container 212 ms

Next:
......

```
> [!tip]
> - 第二轮回复应包含 **`ORCHID`**，证明 Agent 已运行且会话保留了上下文。
> - 交互中偶尔会因会话首次冷启动超时或刚部署完的瞬态 token/APIM 延迟，导致响应错误。通常**重试即可**

```bash
# 使用上一步返回的 session ID 查看系统与控制台日志
azd ai agent monitor --session-id "<session-id>" --type system --tail 100
azd ai agent monitor --session-id "<session-id>" --type console --tail 100
```

同时检查 Agent 日志及 APIM 诊断，确认请求经过 APIM 的 `/foundry-aks` 端点，并到达新项目。应该在日志中看到类似：
```text
HTTP Request: POST https://apim-agenthost-17fcbb.azure-api.net/foundry-aks/openai/v1/responses "HTTP/1.1 200 OK"
```

---
- 验证 Agent 运行在 BYO-AKS 中（而不是 Foundry 自托管的运行环境）

检查当前 BYO-AKS 中的 namespace：
```bash
kubectl get ns
```

输出类似：
```text
 NAME                               STATUS   AGE
default                            Active   17h
foundry-agent-project-378f0f3432   Active   17h
foundry-system                     Active   17h
kube-node-lease                    Active   17h
kube-public                        Active   17h
kube-system                        Active   17h
```
> [!tip]
> 应该看到类似 `foundry-agent-project-xxxxxxxxxx` 的namespace

检查 `foundry-agent-project-xxxxxxxxxx` namespace 中运行的pod：
```bash
kubectl get pods -n foundry-agent-project-xxxxxxxxxx
```

类似输出：
```text
NAME                                                              READY   STATUS    RESTARTS   AGE
sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd58mqhv6   3/3     Running   0          2m3s
```

检查 Pod 的详细细节：
```bash
kubectl describe pod sbx-xxxxx -n foundry-agent-project-xxxxxxxxxx
```

类似的详细输出：
```text
Name:                 sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd58mqhv6
Namespace:            foundry-agent-project-378f0f3432
Priority:             0
Priority Class Name:  foundry-sandbox-workload
Runtime Class Name:   kata-vm-isolation
Service Account:      foundry-agent-sandbox
Node:                 aks-sandbox-72039573-vmss000001/10.40.4.5
Start Time:           Wed, 30 Dec 2026 04:08:32 +0000
Labels:               agents.ai.azure.com/sandbox=sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd5894b55
                      agents.ai.azure.com/scope=foundry-agent-project-378f0f3432
                      agents.ai.azure.com/
......
Status:               Running
SeccompProfile:       RuntimeDefault
IP:                   10.244.1.233
IPs:
  IP:           10.244.1.233
Controlled By:  ReplicaSet/sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd5894b55-5f7448cff5
Containers:
  foundry-sandbox-agent:
......
Events:
  Type     Reason                 Age                  From               Message
  ----     ------                 ----                 ----               -------
  Normal   Scheduled              3m2s                 default-scheduler  Successfully assigned foundry-agent-project-378f0f3432/sbx-6f8d89228a6e437f8a5c2ccde6-a39b51ada183063e90b21e7bd58mqhv6 to aks-sandbox-72039573-vmss000001
......
  Normal   Pulled                 3m1s                 kubelet            spec.containers{agent}: Container image "acragenthost17fcbb.azurecr.io/foundry-agent-on-aks/foundry-agent-on-aks-foundry-on-aks@sha256:a225200663af51526c4bc974c170333ffcb5cf8f1ad47ecbff4809b513ca01ce" already present on machine and can be accessed by the pod
......
```
> [!tip]
> 能看到有明确的信息，证明 **Agent 运行于 BYO-AKS，而不是 Foundry 自己托管的基础设施中**：
> - Priority Class Name 和 Runtime Class Name （kata-vm-isolation）
> - Node：明确指明是 BYO-AKS 中的节点（包括节点IP）
> - Pod IP：明确落入创建 BYO-AKS 时指定的 `--pod-cidr`(查看 `setup.sh`)
> - Event：明确说明 Pod 被指派到 BYO-AKS 的节点 （Successfully assigned ... to aks-sandbox-72039573-vmss000001）

---
- 检查 Agent 在 Foundry 中的管理

进入 Foundry project 门户，在 **`Build -> Agents`** 中，可以看到 Agent `foundry-agent-on-aks` 以 **`Hosted`** 方式运行：

![module-02-faks-portal-agent-list](../../pic/module-02-faks-portal-agent-list.png)

点击 `foundry-agent-on-aks` 进入 Playground，验证会话正常工作；同时查看 `Details`、`Traces`、`Monitor` 等标签，验证 Agent 在 Foundry project 中的管理功能正常。

## 清理资源

> [!important]
> 资源组和共享资源还供其他模块使用：不要将它们作为本模块清理对象。

`cleanup.sh` 仅清理本模块的专用资源，同时保留 module-01 共享资源。清理的本模块专用资源包括：
- 删除并永久 purge Foundry 账户 `foundry-aks-<SN>`
- 移除专用 APIM API/backend
- 删除 AKS 集群 `aks-foundry-aks-<SN>`
- 删除专用 UAMI `id-foundry-aks-hosting-<SN>` / `id-foundry-aks-snapshots-<SN>`
- 删除 Private Endpoint `pe-stfaks<SN>-blob` 及专用快照存储 `stfaks<SN>`
- 云端清理成功后，自动移除本目录下本地生成的 `.azure/` 和 `agent-src/`：

```bash
# 仅预览解析出的资源名称，不执行删除。
bash ./cleanup.sh

# 执行删除，并永久 purge Foundry 账户（不可恢复）；提示时输入 delete foundry-on-aks 确认。
bash ./cleanup.sh --execute
```

> [!note]
> 实测完整执行 `cleanup.sh --execute` 通常需要约 **15–20 分钟**。耗时主要集中在两处 Azure 控制面异步操作：一是按顺序删除嵌套的 Foundry 项目、等待后台 `capabilityHosts` 与托管账户状态收敛后再删除并 purge `foundry-aks-<SN>`（此阶段必须先于删除 AKS 完成，以确保 Foundry 能安全卸载托管组件）；二是删除 AKS 集群 `aks-foundry-aks-<SN>` 及其自动托管的节点资源组（包含 Kata 沙盒节点池和网络资源）。脚本会在结束时输出起止时间与总用时。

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


