# Azure 上的智能体托管研讨会

> 🌐 语言 / Language: [English](readme.md) | **中文**

## 研讨会简介

本研讨会将带你踏上一段实用的 Azure 智能体托管之旅：
- 基础部分：你将从共享基础设施入手，比较和动手练习适用于企业和消费者场景的三种部署方案，最后了解成本和生产环境强化指南。
- 扩展部分：你将把在**基础部分**掌握的智能体部署经验，结合多智能体编排、智能体通信、向量化存储和检索等技术练习，实现完整的模拟业务流程。

<!-- > 📊 **更喜欢幻灯片？**
>
> 打开[简介](https://oxcp.github.io/ainotes/agenthost/module-00/)，逐步浏览研讨会内容。 -->

> [!TIP]
> 为获得更好的阅读和导航体验，请使用 [Azure 上的智能体托管研讨会指南](https://oxcp.github.io/ainotes/markdown-viewer.html?file=agenthost/README_CN.md)。

---

## 研讨会大纲

### 基础部分：
- **目标场景**：ToB 企业场景和 ToC 消费者场景，两者在隔离、扩展、身份验证和成本方面各有不同的优先级。
- **解决方案（有关详细信息，请参阅[方案设计](./module-00/README_CN.md)）**：
  - **解决方案 A**：Microsoft Foundry Hosted Agent（ToB 托管）— 最快捷的入门路径，提供原生状态和身份验证，以及强大的治理和安全性；支持 **Foundry 托管基础设施**，也可选 **Foundry Hosted Agent on AKS（BYO-AKS）** 在用户管理的 AKS 上运行，同时仍由 Foundry 执行 Agent 管理。
  - **解决方案 B**：AKS + agent-sandbox 沙盒（ToB / ToC）— 高度可定制：满足 ToB 特有的企业技术要求，或针对 ToC 优化成本和性能。
  - **解决方案 C**：ACA 沙盒（ToC / ToB） — 服务托管的沙盒隔离，支持挂起/恢复，快照保持运行状态。
    <!-- - **可选学习路径**：ACA Dynamic Sessions — 使用 Hyper-V 隔离的会话池，实现低延迟的临时执行。 -->
- **已实现的功能**：状态持久化、缩容到零、隔离、Entra ID 身份验证以及 AI Gateway 集成。

### 扩展部分：
- **[Module 06：多智能体业务场景](./module-06/readme_CN.md)**：同时托管 5 个智能体，并使用 A2A 智能体间通信和 LangGraph 编排协作五个智能体，实现模拟的业务场景，包括数据处理、企业知识库、业务分析和计划等。
- 支持选择 **Azure HorizonDB**（默认）或 **Azure Database for PostgreSQL Flexible Server** 作为结构化数据与向量的存储和检索。

## 先决条件（研讨会开始前）

可以选择以下任一种方式，准备运行研讨会脚本和命令的环境：

1. **使用自己已有的环境**，例如 Linux 控制台、WSL
2. **部署控制台 VM**，如果不打算自行设置环境和工具，可以借助 [控制台 VM 模板](./az-toolbox-vm/README_CN.md) 中的模板，一键式部署一台包含研讨会执行所需工具的 控制台VM
3. **Azure Cloud Shell**

> [!tip]
> - 如果没有常用的动手操作环境，选择方式2 **部署控制台 VM** 以快速准备控制台 VM，并预装所需的工具。安装的控制台 VM 会额外产生Azure资源消耗
> - Azure Cloud Shell 已包含本研讨会大部分所需工具，但 Module 06 所需的 `aca` CLI 可能仍需单独安装。使用Azure Cloud Shell 需要注意空闲导致会话超时。会话超时将导致会话变量和临时安装的工具丢失，但已配置持久存储上的内容则可以保留。

无论使用哪种环境，均需检查并满足研讨会执行的先决条件。
以下是本研讨会各个练习模块所需满足的先决条件清单：

| 范围 | 要求 |
|---|---|
| 通用 / Module 01 | Linux/WSL、Bash 4+，Azure CLI 2.80.0+、有效 Azure 登录、所需的 26 项 ARM 操作权限、`git`、`curl`、`jq` 和 Bicep 0.48.1+。 |
| Module 02 | Azure Developer CLI（`azd`）、有效 azd 登录、`microsoft.foundry` 扩展和 Foundry User 角色。 |
| Module 03 | `kubectl`、ACR 远程生成/推送权限，以及支持 AKS Pod Sandboxing 的 Azure CLI。 |
| Module 04 | Container Apps 扩展和 Container Apps SandboxGroup Data Owner 角色；复用 Module 03 的 ACR/镜像。 |
| Module 06 | <ul><li>建议先完成 Modules 01 + Module 04。如果希望独立验证 Module 06，可借助 Module 06 备选脚本 `quick-prepare.sh` 创建所需基础设施、部署 SandboxGroup 并连接到 `aca-subnet`。</li><li>Azure CLI/Bicep、`jq`、`curl`，以及独立 `aca` CLI、ACA 认证、`openssl`、GNU coreutils 的 `timeout` / `realpath`（支持 `-m`）。</li><li>清理脚本还需 GNU `find`、`sort` 和 `sha256sum`。</li></ul> |

> [!important]
> Module 06 复用 Modules 01/04 的资源组、区域、存储账户、ACR、Foundry/APIM、UAMI 和 SandboxGroup；请保留资源组的 `deploymentSN` 标签。

借助本研讨会提供的检查脚本 `check-prerequisites.sh`，检查所需工具的安装状态、账户权限及其他先决条件。

请登入您的操作环境，从研讨会的 GitHub 仓库中获取检查器 `check-prerequisites.sh` 到本地：

```bash
curl -fsSL https://raw.githubusercontent.com/oxcp/ainotes/main/agenthost/check-prerequisites.sh -o check-prerequisites.sh
```
> [!tip]
> 如果暂时还没有安装工具curl，请从浏览器中访问以上地址，复制 `check-prerequisites.sh` 的内容，并保存到您登录的操作环境的本地文件 `check-prerequisites.sh`。

运行检查器，获取工具安装状态及其他先决条件检查结果：

> [!tip]
> 通过浏览器复制下来的 `check-prerequisites.sh` 内容，可能需要把其中 Windows 的 CRLF (\r\n) 转成 Linux 的 LF (\n)。

```bash
sed -i 's/\r$//' check-prerequisites.sh # 只在需要把 Windows CRLF (\r\n) 转成 Linux 的 LF (\n) 时运行
bash check-prerequisites.sh
```
检查器按模块对结果进行分组，清晰标识已通过和未通过的要求，并为每个失败的检查提供修复参考链接。

输出将类似于以下内容：

```text
Agent Hosting on Azure Workshop - Prerequisite Check
------
[01/22] Checking Azure CLI 2.80.0+...
[02/22] Checking active Azure login...
[03/22] Checking workshop deployment permissions...
[04/22] Checking curl installation...
[05/22] Checking jq installation...
[06/22] Checking Bicep 0.48.1+...
[07/22] Checking Azure Developer CLI installation...
[08/22] Checking active azd login...
[09/22] Checking Microsoft Foundry azd extension...
[10/22] Checking Foundry User role...
[11/22] Checking kubectl installation...
[12/22] Checking ACR remote build permissions...
[13/22] Checking Azure CLI support for AKS Pod Sandboxing...
[14/22] Checking Container Apps preview extension...
[15/22] Checking Container Apps SandboxGroup Data Owner role...
[16/22] Checking independent ACA CLI...
[17/22] Checking ACA authentication...
[18/22] Checking OpenSSL installation...
[19/22] Checking GNU timeout installation...
[20/22] Checking GNU realpath installation...
[21/22] Checking cleanup filesystem utilities...
[22/22] Checking sed for the optional preparation helper...

Common prerequisites for all modules
Prerequisite                             | Result     | Details
-----------------------------------------+------------+-----------------------------------------
Azure CLI 2.80.0+                        | Pass       | Installed: 2.85.0
Active Azure login                       | Pass       | <subscription-name> (<subscription-id>)
Workshop deployment permissions          | Pass       | All 26 required ARM actions are allowed

Module 01
Prerequisite                             | Result     | Details
-----------------------------------------+------------+-----------------------------------------
curl installed                           | Pass       | Installed: 8.15.0
jq installed                             | Pass       | Installed: 1.8.1
Bicep 0.48.1+                            | Pass       | Installed: 0.48.1

Module 02
Prerequisite                             | Result     | Details
-----------------------------------------+------------+-----------------------------------------
Azure Developer CLI installed            | Pass       | Installed: 1.27.0
Active azd login                         | Pass       | azd authentication is active
Microsoft Foundry azd extension          | Pass       | microsoft.foundry is installed
Foundry User role                        | Pass       | Role assignment found for the current subscription

Module 03
Prerequisite                             | Result     | Details
-----------------------------------------+------------+-----------------------------------------
kubectl installed                        | Pass       | Installed: v1.35.0
ACR remote build permissions             | Pass       | All 4 required ACR build and push actions are allowed
Azure CLI for AKS Pod Sandboxing         | Pass       | Installed: 2.85.0

Module 04
Prerequisite                             | Result     | Details
-----------------------------------------+------------+-----------------------------------------
Container Apps preview extension         | Pass       | containerapp 1.3.0b4 (preview enabled)
SandboxGroup Data Owner role             | Pass       | Role assignment found for the current subscription

Module 06
Prerequisite                             | Result     | Details
-----------------------------------------+------------+-----------------------------------------
Independent ACA CLI                      | Pass       | aca 1.0.0-preview.5; required manifest/disk commands available
ACA authentication                       | Pass       | aca authentication is active; guest identity still needs separate configuration
OpenSSL installed                        | Pass       | OpenSSL 3.0.0
GNU timeout installed                    | Pass       | timeout (GNU coreutils) 9.4
GNU realpath installed                   | Pass       | realpath (GNU coreutils) 9.4; -m supported
Cleanup filesystem utilities             | Pass       | GNU find, sort and sha256sum are available
sed for preparation helper               | Pass       | sed is available for optional quick-prepare.sh; kubectl is checked in Module 03

Summary: 22 passed, 0 skipped, 0 failed
Workshop readiness: Ready to start.
Module 06: follow its guide to reuse earlier resources; this checker does not repeat resource discovery or permission checks for that module.
Preflight does not verify secrets, model/Blob calls or live Agent health. Follow the Module 06 deployment and business-flow checks.
```
> [!TIP]
> 1. 如果**所有模块的通用先决条件**和**模块 01**中没有失败的检查，脚本会报告 `Workshop readiness: Ready to start`，此时你可以开始研讨会。
> 2. 在开始某个模块之前，只要对应模块的先决条件检查通过即可。因此，即使**Modules 02–04 或 06**的先决条件检查失败，只要 **Module 01**的先决条件满足，就可以先开始 Module 01。
> 3. 在研讨会开始之前，Azure Container Registry 尚未部署，因此 `check-prerequisites.sh` 会将 **ACR 远程生成权限**检查报告为 `Skipped`。完成模块 01 后，请再次运行检查器以验证这些权限。模块 03 使用 ACR Task 制作容器镜像。
> 4. **模块 03** 和**模块 04**共享同一个 Azure Container Registry 和容器映像。因此，已部署且可访问的 ACR 是模块 03 和模块 04 的共同先决条件。
> 5. **模块 06** 需复用 **模块 03** 和**模块 04** 使用的ACR，因此，已部署且可访问的 ACR 也是模块 06 的先决条件之一，但模块 06 不会复用模块 03 和 模块 04 的镜像。**模块 06** 会上传新创建的智能体镜像。

如果 `check-prerequisites.sh` 检查发现所需的任何操作权限不足，它将列出每个缺失的操作权限，如下所示：

```text
Missing 2 required ARM action(s); see the list below

Fix suggestion:
- Missing ARM action: Microsoft.Authorization/roleAssignments/write
- Missing ARM action: Microsoft.ContainerService/managedClusters/write
- Permission guidance: https://learn.microsoft.com/azure/role-based-access-control/role-assignments-portal-subscription-admin
```

---

## 如何使用本研讨会

1. 创建一个用于存储研讨会文件的本地目录（例如 `myworkshop`），然后进入该目录：

  ```bash
  mkdir myworkshop
  cd myworkshop
  ```

2. 使用稀疏签出克隆存储库，进入生成的 `ainotes` 目录，然后签出 `agenthost` 目录：

  ```bash
  git clone --depth 1 --filter=blob:none --sparse https://github.com/oxcp/ainotes/
  cd ainotes
  git sparse-checkout set --no-cone '/agenthost/'
  ```

这将下载 `agenthost` 研讨会所需的内容。

---

## 研讨会模块

| 模块 | 主题 | 时长 | 目的 |
|---|---|---|---|
| [module-00](./module-00/README_CN.md) | 方案设计 | 10 分钟 | 了解目标场景、智能体状态模式和三种托管解决方案。 |
| [module-01](./module-01/README_CN.md) | 核心基础设施设置 | 20 分钟 | 部署所有托管解决方案共用的 Azure 基础设施。 |
| [module-02](./module-02/README_CN.md) | 解决方案 A：Foundry Hosted Agent | 50 分钟（方案 1：20 分钟，方案 2：30 分钟） | 部署 Foundry 托管智能体，提供两种运行方案：[Foundry 托管基础设施](./module-02/README_CN.md#foundry-hosted-agent) 或 [用户管理的 AKS（BYO-AKS）](./module-02/foundry-on-aks/README_CN.md)，支持原生状态、身份验证、治理与 APIM AI Gateway 集成。 |
| [module-03](./module-03/README_CN.md) | 解决方案 B：AKS + agent-sandbox | 30 分钟 | 在 AKS 上部署可定制的智能体运行时，具备沙盒隔离、持久状态和工作负载标识。 |
| [module-04](./module-04/README_CN.md) | 解决方案 C：ACA Sandboxes | 30 分钟 | 在 ACA Sandboxes 中部署具有微型 VM 隔离及挂起/恢复功能的智能体。<!-- ，并探索作为可选路径的 Dynamic Sessions。 --> |
| [module-05](./module-05/README_CN.md) | 总结与资源释放 | 5 分钟 | 比较解决方案，梳理选型指南、成本优化和生产环境强化建议，并在不继续 Module-06 或已完成该模块后释放研讨会资源。 |
| [module-06](./module-06/readme_CN.md) | 扩展练习：多智能体业务场景 | 60 分钟 | 模拟业务场景，部署 5个 智能体，通过多智能体间的编排和协作，处理上传的业务数据，并据此做智能分析和计划。 |

> [!NOTE]
> - **核心研讨会（模块 00–05）**：145 分钟，包含 **动手练习（模块 01–04）**：130 分钟（其中模块 02 合计 50 分钟：方案 1 为 20 分钟，方案 2 为 30 分钟）。
> - **Module 06 多智能体业务场景**：建议额外安排 60 分钟。
> - **包含 Module 06 的总时长**：205 分钟（3 小时 25 分钟）。

> [!tip]
> - 各练习模块在设计上彼此独立，在完成 Module-01 创建共享基础设施后，可以直接前往 `module-02`, `module-03`, `module-04`, `module-06` 中任意模块继续练习
> - 虽然 `module-06` 不必须依赖 `module-04`，因 `module-06` 使用 `ACA Sandbox` 运行多智能体，仍然建议先完成 `module-04` 后再继续 `module-06`。

---

## 目录和文件结构

```text
agenthost/
├── .gitignore                   ← 研讨会目录的 Git 忽略规则
├── readme.md                    ← 研讨会概述、先决条件、模块和结构
├── README_CN.md                 ← 中文研讨会指南
├── check-prerequisites.sh       ← 检查工具、Azure 登录、扩展、权限和 RBAC 角色
├── az-toolbox-vm/
│   ├── README.md                ← 工具箱 VM 部署、验证和故障排查指南
│   ├── README_CN.md             ← 中文工具箱 VM 指南
│   ├── main.bicep               ← Ubuntu 工具箱 VM 的基础设施源文件
│   ├── main.json                ← 生成的 Azure 门户自定义部署模板
│   ├── uiFormDefinition.json    ← 按认证方式动态显示凭据的门户表单
│   ├── cloud-init.yaml          ← 首次启动配置与统一工具验证
│   ├── .gitattributes           ← 文件属性与换行规则
│   └── scripts/
│       └── verify-tools.sh      ← 验证工具版本和用户范围扩展
├── pic/                         ← 研讨会截图，包括 toolbox-vm-deployment.png
├── module-00/
│   ├── .gitignore               ← 排除旧网页入口/资源（index.html 跳转到 design.html）及 *notused* 文件
│   ├── README.md                ← 体系结构决策、场景和解决方案比较
│   ├── README_CN.md             ← 中文简介指南
│   ├── design.html              ← 交互式研讨会设计幻灯片
│   ├── design_CN.html           ← 中文设计幻灯片，含 60 分钟 Module-06 扩展部分
│   ├── timer-en.html            ← 英文研讨会计时器
│   └── timer.html               ← 中文研讨会计时器
├── module-01/
│   ├── README.md                ← 核心基础设施设置步骤
│   ├── README_CN.md             ← 中文基础设施设置指南
│   ├── setup.sh                 ← 一步式包装器：运行 main.bicep 部署 (az deployment sub create)
│   ├── main.bicep               ← 订阅范围的 Bicep 入口点
│   ├── core.bicep               ← 共享 sboxvnet-<SN>/子网、Blob Private Link/DNS、Storage、APIM、标识和 Foundry 堆栈
│   ├── deploy-storage-private-link.sh ← 在已有共享 VNet 中修复/重新应用 Blob Private Link
│   └── storage-private-link.bicep ← 默认 Blob Private Endpoint 和 Private DNS 连接
├── module-02/
│   ├── README.md                ← 解决方案 A 概览（Foundry 托管与 BYO-AKS）及方案 1 部署步骤
│   ├── README_CN.md             ← 中文解决方案 A 概览及方案 1 部署指南
│   ├── azure.yaml               ← azd init 使用的托管智能体清单（引用 agent-src）
│   ├── ai-gateway-inbound-policy.xml ← 可选的 APIM 入站策略片段
│   ├── agent-src/               ← Agent Framework 应用源代码（方案 1 与方案 2 共用）
│   │   ├── main.py              ← 托管智能体应用入口
│   │   ├── requirements.txt     ← Python 依赖项
│   │   ├── Dockerfile           ← 智能体容器映像
│   │   ├── .azdignore           ← azd 打包排除项
│   │   └── .dockerignore        ← 容器生成排除项
│   └── foundry-on-aks/          ← 方案 2：在用户管理的 AKS 上运行 Foundry 托管智能体（BYO-AKS）
│       ├── README.md            ← BYO-AKS 预配、验证和清理指南
│       ├── README_CN.md         ← 中文 BYO-AKS 指南
│       ├── setup.sh             ← 端到端 BYO-AKS 预配脚本（复用 module-01 共享 VNet/UAMI/ACR/APIM）
│       ├── provision_aks.sh     ← AKS 集群与 Kata 沙盒节点池预配辅助脚本
│       ├── cleanup.sh           ← 安全清理脚本（删除并 purge Foundry 账户、AKS、专用 UAMI 与快照存储）
│       ├── azure.yaml           ← 绑定到 BYO-AKS Foundry 项目和 /foundry-aks APIM 路由的 azd 清单
│       ├── resources.bicep      ← 复用 module-01 VNet/foundry-aks-subnet/UAMI/ACR/DNS，创建快照存储与专用 UAMI
│       ├── hosting-permissions.bicep ← AKS 托管、快照联合身份和 ACR 拉取所需 RBAC
│       ├── foundry.bicep        ← 带 ManagedCluster（AKS）托管配置的 Foundry 账户
│       ├── foundry-project.bicep ← Foundry 项目、gpt-5.4-mini 模型部署和 ACR 连接
│       ├── apim-gateway.bicep   ← 在共享 APIM 中新增专用 /foundry-aks API、backend、策略及 RBAC
│       └── tests/               ← 模拟部署流、网关模板、客户端和清理脚本测试
├── module-03/
│   ├── README.md                ← AKS + agent-sandbox 准备、部署、验证和体系结构说明
│   ├── README_CN.md             ← 中文 AKS 沙盒指南
│   ├── prepare-agent-sandbox.sh ← 准备 AKS、Kata 节点池、控制器、机密、Blob CSI 存储和 Sandbox 清单
│   ├── build-container-image.sh ← 独立 ACR 构建 agent-host:${IMAGE_TAG:-latest}；不依赖 AKS
│   ├── aks.bicep                ← 共享 aks-subnet 中的 AKS CNI Overlay、控制平面 UAMI Network Contributor、Blob CSI 和 Workload Identity
│   ├── aks-kubelet-rbac.bicep   ← AKS kubelet 标识的基于主体的 AcrPull 和 Blob CSI RBAC
│   ├── agent-storage.yaml.example ← Blob CSI StorageClass、静态 PV 和 PVC 模板
│   ├── agent-sandbox.yaml.example ← Sandbox、Workload Identity 服务帐户、卷装载和 Service 模板
│   └── agent-src/               ← POC 智能体映像源代码（共享智能体映像的生成上下文）
│       ├── app/
│       │   ├── main.py          ← 智能体应用入口
│       │   ├── portal.html      ← 智能体聊天 Web 界面
│       │   ├── readme.md        ← 应用使用说明
│       │   └── .env.example     ← 应用环境变量示例
│       ├── Dockerfile           ← 多阶段 Python 映像（生成上下文 = agent-src/）
│       ├── requirements.txt     ← Python 依赖项
│       ├── lifecycle-hook.sh    ← SIGTERM pre-stop 挂钩：状态已持久化在 Blob 中（无操作日志）
│       ├── README.md            ← agent-src 使用说明
│       └── .dockerignore        ← 容器生成排除项
├── module-04/
│   ├── README.md                ← 研讨会路径：ACA Sandboxes
│   ├── README_CN.md             ← 中文 ACA 沙盒指南
│   ├── sandbox.bicep            ← SandboxGroup（真正的 Sandboxes、微型 VM 边界、挂起/恢复）+ UAMI AcrPull 角色
│   └── sandbox-deploy.sh        ← 复用模块 03 映像 + SandboxGroup + 磁盘映像 + 沙盒管理
├── module-05/
│   ├── README.md                ← 总结与资源释放：方案比较、选型、成本优化、生产环境强化及资源释放说明
│   ├── README_CN.md             ← 中文总结与资源释放指南
│   └── cleanup.sh               ← 清理运行时/网络资源、部署记录及研讨会资源组
└── module-06/
    ├── readme.md                ← 多智能体业务场景：完整安装、部署、上传/向量化和聊天操作指南
    ├── readme_CN.md             ← 中文多智能体业务场景指南
    ├── quick-prepare.sh         ← 准备 Module-01 基础设施、Module-04 SandboxGroup 及必需的 aca-subnet 连接
    ├── deploy.sh                ← 自动前置检查后直接部署、通用配置发现及阶段选择
    ├── deploy-storage.sh        ← 仅在 Module-01 已有存储中增量 ARM 预配私有 data 容器
    ├── deploy-models.sh         ← 部署 embedding 并扩展已有 APIM 路由；已有授权保持不变
    ├── deploy-database.sh       ← 数据库验证/预配及 HorizonDB 配置/管理员辅助函数
    ├── build-images.sh          ← 五个远程 ACR 构建，共用 agent-src 构建上下文
    ├── deploy-aca.sh            ← 五个沙箱的配置、挂载、迁移、启动与就绪检查
    ├── cleanup.sh               ← 清理 Module-06 专属资源和生成配置，保留 Modules 01–04 共享资源
    ├── bicep/
    │   ├── storage.bicep        ← 私有 data 容器；existing 账户/Blob 服务
    │   ├── embedding.bicep      ← embedding 模型及 APIM 操作/后端/策略；不修改 RBAC
    │   ├── database.bicep       ← 统一提供程序选择；不重复创建共享资源
    │   ├── horizondb.bicep      ← HorizonDB 后端
    │   └── postgresql.bicep     ← PostgreSQL Flexible Server 后端
    ├── common/
    │   ├── aca-config.jq        ← 共享受保护五角色配置验证
    │   ├── cleanup-aca.jq       ← 沙箱、磁盘、快照和卷的清理归属及引用校验
    │   ├── cleanup-ownership.sh ← embedding/APIM 子资源归属记录与清理安全校验
    │   └── resolve-identity.sh  ← 为各阶段解析 Module-01 UAMI 标识
    ├── sample-data/             ← 实际业务样本，不进入 Agent 镜像
    │   ├── 01_capgemini_consumer_trends_2025-pages-000001-000020.pdf ← Capgemini 报告，第 1–20 页
    │   ├── 02_ryder_ecommerce_consumer_study_2025-pages-000001-000020.pdf ← Ryder 报告，第 1–20 页
    │   ├── 03_customer_reviews-rows-000001-002000.csv ← 客户评论，第 1–2000 行
    │   └── 04_financial_sample-rows-000001-000700.csv ← 财务数据，700 行
    └── agent-src/               ← 五个 Agent 共用的镜像构建上下文
        ├── README.md            ← 英文源码与运行说明
        ├── readme_CN.md         ← 中文源码与运行说明
        ├── pyproject.toml       ← Python 依赖、打包和开发工具配置
        ├── MANIFEST.in          ← Python 源码分发包的资源包含/排除规则
        ├── .dockerignore       ← Docker 构建上下文排除规则
        ├── .env.example        ← 本地开发环境变量示例；不是沙箱部署配置
        ├── .gitignore          ← 排除本地环境、凭据和生成文件
        ├── .gitattributes      ← 源码文件属性与换行规则
        ├── compose.yaml        ← 可选本地开发 Compose 配置
        ├── compose.agents.yaml ← 可选五 Agent 本地 Compose 配置
        ├── chat_agent/         ← Chat UI/API、Dockerfile 和中英文 README；static/ 为前端资源
        ├── orchestrator_agent/ ← LangGraph 编排、A2A 路由、Dockerfile 和中英文 README
        ├── data_processing_agent/ ← 数据提取/向量化、Dockerfile 和中英文 README
        ├── rag_agent/          ← 向量检索、Dockerfile 和中英文 README
        ├── sql_agent/          ← 只读结构化查询、Dockerfile 和中英文 README
        ├── docs/               ← 八组中英文文档，共 16 个 Markdown 文件
        │   ├── architecture*.md ← 架构与组件职责
        │   ├── cli-deployment*.md ← 统一 CLI 部署与配置
        │   ├── data-processing*.md ← 上传、摄取与向量化
        │   ├── implementation-report*.md ← 历史实现与验收报告
        │   ├── orchestration*.md ← LangGraph 规划、A2A 协作与审核
        │   ├── sandbox-deployment*.md ← AKS / ACA 部署路径
        │   ├── security*.md     ← 身份认证、数据边界与运维
        │   └── workshop-guide*.md ← 研讨会数据与演示指南
        ├── shared/             ← Agent 共用的配置、A2A、数据库、模型、存储和图表代码
        └── migrations/
            ├── __init__.py
            └── 001_initial.sql ← 初始 schema；由 Orchestrator 沙箱中的迁移命令执行

```
