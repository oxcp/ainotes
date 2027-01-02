<!-- Copyright (c) Microsoft Corporation. Licensed under the MIT License. -->

# CetiRun 自动化安装指南

本目录提供两种 CetiRun 安装方式：运行可重复、分阶段执行的 [install.sh](https://github.com/oxcp/ainotes/blob/dev/cetirun-lab/setup/install.sh) 脚本，或使用交互式 [CetiRun 安装 agent](https://github.com/oxcp/ainotes/blob/dev/cetirun-lab/setup/agent/cetirun-install.agent.md)。两者均覆盖从 Azure 环境准备到部署和验收的流程，但操作方式和授权策略不同。

> **安全边界**：脚本将真实配置、私有 `kubeconfig`、CA 私钥、凭据文件和部署日志保存在仓库外的 `PRIVATE_DIR`（默认 `~/.cetirun-<tag>`，权限 `700`/`600`），不会修改全局默认 Azure 订阅或 `~/.kube/config`，也不在输出中打印任何密钥明文。使用 agent 时同样应在仓库外安全保存私有文件；切勿将凭据发到聊天或提交到仓库。

---

## 目录内容

- [install.sh](https://github.com/oxcp/ainotes/blob/dev/cetirun-lab/setup/install.sh)：主自动化安装脚本（支持交互式补齐参数、每阶段确认、`--yes`、`--dry-run`、`--from-stage`、`--only-stage`）。
- [config.example.env](https://github.com/oxcp/ainotes/blob/dev/cetirun-lab/setup/config.example.env)：全量可配置参数的合成示例模板。
- [cetirun-install.agent.md](https://github.com/oxcp/ainotes/blob/dev/cetirun-lab/setup/agent/cetirun-install.agent.md)：交互式安装、验收和故障排查 agent。

---

## 前置要求

1. **Linux / WSL 工作站**，已安装基础工具：`git`、`az`（含 `aks-preview` 扩展且 `az aks update` 支持 `--enable-gateway-api`）、`kubelogin`、`python3`（+ `PyYAML`）、`openssl`（OpenSSL 3）、`docker`（含 `buildx`）、`jq`、`make`、`curl`。
   - 使用脚本时，若本机缺少 `bicep`、`helm`（Helm 3）或 `kubectl`（与目标 Kubernetes 版本相差超过 1 个 minor），阶段 0 会在 `AUTO_INSTALL_TOOLS="true"` 时按 `scripts/ci/tools.json` 及官方 SHA256 自动安装到 `~/.local/bin`（不覆盖 `/usr/local/bin`）。agent 则不会自动安装或升级工具。
2. **Azure CLI 登录会话**：当前登录账号需具备：
   - 目标订阅上的资源组创建、功能/提供程序注册（`ManagedGatewayAPIPreview`、`Microsoft.ContainerService`、`Microsoft.Kusto`）及 RBAC 分配权限（如 `Owner`）；
   - Microsoft Entra 租户中创建安全组、Web 应用、Service Principal、联合凭据与 `AgentIdentityBlueprint` 的权限；
   - 目标 Microsoft Foundry / Azure OpenAI 资源上的 RBAC 分配权限（当使用 `FOUNDRY_AUTH_MODE="entra-sp"` 时）。
3. **Portal 登录账号别名规则**：登录用户的 `preferred_username` `@` 前缀只能包含小写字母、数字和连字符（`-`），不能包含 `.` 或 `_`。

---

## 快速开始：选择一种安装方式

### 共同准备：获取安装文件与固定发布版本

先获取本目录的安装文件，再克隆要部署的 CetiRun 发布 tag。以下示例将两个仓库放在同一父目录，使用脚本默认的 `v0.2.4`：

```bash
git clone --branch dev --single-branch https://github.com/oxcp/ainotes.git
git clone --branch v0.2.4 --single-branch https://github.com/Azure/cetirun.git
cd cetirun
git rev-parse HEAD
git status --short
git describe --tags --exact-match HEAD
```

`git rev-parse HEAD` 显示当前提交哈希，`git describe` 应显示 `v0.2.4`。因为检出的是 tag 而不是分支，Git 会显示 detached HEAD；这是预期状态。`git status --short` 没有输出时，当前工作树没有未提交改动。

若要部署其他版本，请选择对应的发布 tag，并以该版本的源码和文档为准。

### 方式一：运行安装脚本

以下命令从上一步的 `cetirun` 仓库根目录执行。安装文件来自 `ainotes`，不包含在上游 CetiRun 发布版本中；先复制到上游仓库的 `setup` 目录，使脚本能找到正确的 Git 仓库：

```bash
mkdir -p setup
cp ../ainotes/cetirun-lab/setup/install.sh setup/
cp ../ainotes/cetirun-lab/setup/config.example.env setup/
```

这些复制的文件会出现在当前检出的未跟踪文件中。脚本阶段 0 会另外创建干净的 `v0.2.4` detached worktree 并验证 tag；后续构建和部署使用该 worktree，不使用当前检出中的未提交改动。若部署其他版本，克隆命令中的 tag 和私有配置中的 `RELEASE_TAG` 必须一致。

#### 1. 在仓库外准备私有配置文件

```bash
mkdir -p -m 700 ~/.cetirun-v0.2.4
cp setup/config.example.env ~/.cetirun-v0.2.4/config.env
chmod 600 ~/.cetirun-v0.2.4/config.env
```

编辑 `~/.cetirun-v0.2.4/config.env`，填入你的订阅名称、区域、资源组、AKS 集群名、节点池规格、DNS/TLS 模式以及 Foundry 资源信息。未填写的必填项在运行时也会通过终端交互提示补齐。

#### 2. 先做只读预检（不写入云资源）

```bash
bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --dry-run --only-stage 0
bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --dry-run --only-stage 1
```

#### 3. 运行完整自动化安装

```bash
bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env
```

- 每个会产生写入的阶段开始前都会打印目标、规格与副作用摘要并等待确认；如需无人值守执行，可附加 `--yes`。
- 若某阶段中断，排除原因后可从该阶段继续（全部步骤均幂等设计）：

```bash
bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --from-stage 3
```

- 仅执行端到端验收：

```bash
bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --only-stage 6
```

### 方式二：通过 agent 交互式安装

以 Linux / WSL 上的 GitHub Copilot CLI 为例，需要先安装并登录 Copilot CLI，且允许其访问本地文件和所需工具。以下命令从上一步的 `cetirun` 仓库根目录执行，将 agent 安装到当前用户的 Copilot agents 目录：

```bash
mkdir -p ~/.copilot/agents
cp ../ainotes/cetirun-lab/setup/agent/cetirun-install.agent.md ~/.copilot/agents/
copilot
```

在交互界面输入 `/agent`，选择 **CetiRun 安装**，然后告诉 agent 要安装的发布版本和目标环境。按提示提供订阅、区域、资源规模、预算等信息，并逐阶段审查和授权。agent 会根据所选版本的源码和文档准备环境、执行安装与验收；遇到故障时可要求它排查并提出解决方案，缺少权限、配额或必要的人工操作时会暂停。它不会自动安装或升级缺失工具，也不会在未经明确授权时部署、重试、回滚或删除资源；敏感信息应使用受保护的本地文件或安全交互提供，不要粘贴到聊天中。

也可在 VS Code 中将 agent 文件放入工作区的 `.github/agents/` 并从聊天的 agent 选择器中启用；这会在该工作区产生未跟踪文件，部署时仍应使用干净的发布 tag 检出。两种安装方式择一即可，agent 不要求运行 `install.sh`。

---

## 脚本阶段说明与自动授予的权限

| 阶段 | 执行内容 | 自动处理的权限与适配 |
| --- | --- | --- |
| **0** | 校验/安装 `bicep`、`helm` 3、`kubectl` 1.37.x；创建干净的 `RELEASE_TAG` `git worktree`；验证 MCR 工件与离线 `make bicep-check` | 不改动当前工作树，不覆盖 `/usr/local/bin` |
| **1** | 只读预检目标区域：Kubernetes 1.37+、托管 Istio revision、ADX SKU、vCPU 配额、VM 区域/可用区限制、UPN 别名规则 | `AVAILABILITY_ZONES="auto"` 时若检测到可用区限制，自动切换为非可用区 `[]` |
| **2** | 生成 `cluster.bicepparam` 并离线编译校验；创建资源组；运行 `infra/cluster/deploy.sh`；保存 `stage2-outputs.json`；验证节点与 Kata | 自动在资源组范围授予当前用户 **`Azure Kubernetes Service RBAC Cluster Admin`**；自动启动并关闭 ADX **`enableAutoStop`** |
| **3** | 配置公网 IP DNS 标签或自定义域名；生成自签名 `cetirun-tls` 或拉取固定 `cert-manager` 归档；创建 `sandbox-home` StorageClass、可选共享 Skills、命名空间与 mTLS/Admission 证书；创建 Key Vault、Portal Entra 应用、允许组、Agent Identity Blueprint 与 Authorization 应用 | 自动授予当前用户 **`Key Vault Crypto Officer`**、通过 ARM 控制面创建 RSA-3072 密钥、授予加密托管身份 **`Key Vault Crypto Service Encryption User`**；若策略禁用 Key Vault 公网访问，自动在 AKS VNet 创建 **Private Endpoint + `privatelink.vaultcore.azure.net` Private DNS Zone**；自动为 Portal/Blueprint/Authorization 配置全部 Workload Identity 联合凭据并尝试执行 `admin-consent` |
| **4** | 读取 Foundry OpenAI 端点；配置模型凭据；创建 `cetirun-system` 三个 AI Gateway Secret；当 `ENABLE_GITHUB_OAUTH="true"` 时创建 `cetirun-credentials/github-oauth` Secret 并写入 `broker.values.providers.github`；查询官方 Custom 镜像 digest；生成 `environment.yaml` 并执行离线 `make deploy-plan` | `FOUNDRY_AUTH_MODE="entra-sp"` 时自动创建专用 Entra Service Principal，并在 Foundry 资源上授予 **`Cognitive Services OpenAI User`** 与 **`Azure AI User`**，无需 Foundry API Key；GitHub OAuth Secret 支持从本地纯值文件自动创建（去除换行）或交互隐藏输入 |
| **5** | 确认 ADX 为 `Running`、预热 `kubectl` discovery 缓存，运行 `make deploy`；当 `ENABLE_SANDBOX_EXECUTION="true"`（默认）时，首次部署后自动采集集群拓扑生成 `platform.json`（含 `cetirun-connections-mcp` peer）、创建 `cetirun-system/sandbox-platform` ConfigMap、写入 `sandboxSources` / `sandboxRuntimeDefaultsFromController` / Sandbox Agent Connections（`connectionsMCP.nativeEnabled` 与 `cetirun-connections-mcp.nativeSandbox`）并再次执行 `make deploy-plan` 与 `make deploy`（`public-tls` 模式同步运行 `make deploy-verify`） | 自动确保 ADX 处于运行状态，防止 `cetirun-adx-mon-ingestor` 因 DNS `NXDOMAIN` 超时；自动打通 Portal 读取已批准 HOME StorageClass（`sandbox-home`）以及 Sandbox Agent 使用 **Identities → Add identity** 所需的平台源、MCP 与 RBAC；重跑阶段 4 时若已存在 `sandbox-platform` 会自动保留配置 |
| **6** | 验收 4 个 Helm release、全部 Pod 就绪度、CetiAdmin（Kata + HOME PVC）、Sandbox 平台注册、Operator `CONNECTIONS_MCP_NATIVE_ENABLED`、Portal `SANDBOX_STORAGE_PLATFORM_*` 配置/RBAC、可选 GitHub OAuth Secret 与 Broker 注入、公网 HTTPS `302`/`401` 保护、AI Gateway -> Foundry 实时调用、以及全局 `az`/`kubectl` 上下文未被修改 | 纯只读与非破坏性模型连通测试，不输出任何密钥 |

---

## 常见配置要点

1. **节点池白名单**：所选 VM 规格必须在对应发布版本 `infra/cluster/main.bicep` 的 `@allowed` 列表内（例如 `v0.2.4` 中 `system` 支持 `Standard_D4s_v5` / `Standard_D4ds_v6` / `Standard_D8s_v6`，`agent` 与 `agent2` 均支持 `Standard_D8ds_v6`）。
2. **TLS 模式选择**：
   - `TLS_MODE="public-tls"`：使用 Let's Encrypt HTTP-01 自动签发证书，要求工作站能够通过 HTTPS 访问 `https://dns.google/resolve` 和 `https://cloudflare-dns.com/dns-query`。
   - `TLS_MODE="selfsigned"`：在受限网络无法访问上述公网 DoH 解析器时使用，本地签发覆盖目标域名的 `aks-istio-ingress/cetirun-tls` Secret。
3. **Foundry 关闭 API Key 认证**：保持 `FOUNDRY_AUTH_MODE="entra-sp"`，脚本自动创建专用 Entra Service Principal 并通过 `gateway-provider-keys` 注入 `AZURE_TENANT_ID` / `AZURE_CLIENT_ID` / `AZURE_CLIENT_SECRET`，LiteLLM 自动走 Entra ID 访问 Foundry。
4. **Portal 管理员同意（Admin Consent）**：若阶段 3 提示 CLI 自动 `admin-consent` 未生效且租户禁用用户自助同意，请在 Microsoft Entra 管理中心打开 `cetirun-<CLUSTER_NAME>-portal` → **API permissions** → **Grant admin consent**。
5. **Sandbox 平台注册、Portal StorageClass 选项与 Sandbox Agent Identities**：脚本默认 `ENABLE_SANDBOX_EXECUTION="true"`，会在阶段 5 首次 `make deploy` 完成后自动生成 `~/.cetirun-<tag>/platform.json`（包含 `cetirun-connections-mcp` 的 `topology.peers`）、创建 `cetirun-system/sandbox-platform` ConfigMap，并启用 `sandboxSources`、`sandboxAdmission.podsEnabled`、`cetirun-portal.sandboxRuntimeDefaultsFromController` 以及 Sandbox Agent Connections（`cetirun-operator.connectionsMCP.nativeEnabled` 与 `cetirun-connections-mcp.nativeSandbox`），避免在 Portal 创建 Sandbox 时出现 `Sandbox storage options are not configured`，并确保 Sandbox Agent 页面中 **Identities → Add identity** 可用。生成的 `platform.json` 默认标记 `adapter.qualified: false`，生产环境仍应由平台负责人按 [policy-teams.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/policy-teams.md) 与 [agent-identity.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/agent-identity.md#enable-connections-for-sandbox-agents) 核验实际网络与隔离控制。如需保持 Sandbox 执行关闭，可在私有 `config.env` 中设置 `ENABLE_SANDBOX_EXECUTION="false"`。

> [!TIP]
> **为什么首次安装会执行两次 `make deploy`，以及 AKS 重启是否会导致配置失效？**
> - **首次安装需要两次 `make deploy`**：`sandbox-platform` ConfigMap 中的 `platform.json` 必须写入 `cetirun-ai-gateway` Service 的实际 `ClusterIP`，而该 Service 在第一次 `make deploy` 之后才会创建；同时，启用 `sandboxSources` 的 `make deploy` 在部署前会校验 `sandbox-platform` ConfigMap 已存在。因此首次安装需先完成基础部署，再生成 `platform.json` 并执行第二次 `make deploy` 启用 Sandbox 与 Portal 存储选项。后续重跑阶段 4/5 时，脚本检测到 `sandbox-platform` 已存在，只会执行一次 `make deploy`。
> - **AKS 正常启停或节点/Pod 重启不会导致配置失效**：Kubernetes Service 的 `ClusterIP` 持久化在 etcd 中，只要未删除重建 Service，启停集群后不会变化；且 `platform.json` 对 CoreDNS、AI Gateway 和 Istio Ingress 采用 `podSelector`（标签选择器）而非后端 Pod IP，Pod 滚动重启不受影响。仅当删除重建相关 Service、`sandbox-home` StorageClass、`kata-vm-isolation` RuntimeClass，或切换托管 Istio revision 导致外部 Ingress Deployment UID 变更（或极少数控制面 IP 变更）时，才需要重新生成 `platform.json` 并用 `kubectl replace` 更新 `cetirun-system/sandbox-platform` ConfigMap（无需重装整个平台）。

6. **GitHub Personal OAuth（`ENABLE_GITHUB_OAUTH`）**：默认 `ENABLE_GITHUB_OAUTH="false"`（未注册 GitHub OAuth App 时，点击 **Identities → Add identity → Sign in to GitHub** 会提示 `Sign-in could not be started. Try again.`）。**创建 Kubernetes Secret、写入 `environment.yaml` 与部署均已集成在 `install.sh` 阶段 4–5 中**；仅「在 GitHub 网页端注册 OAuth App 并获取 Client ID/Secret」需要手工完成：
   1. **手工前置（必须）**：在 GitHub 打开 **Settings → Developer settings → OAuth Apps → New OAuth App**，填写：
      - **Homepage URL**：`https://<domain>`（`<domain>` 来源见下方「安装后访问方式」）
      - **Authorization callback URL**：`https://<domain>/api/v1/connections/callback`（注意不要填 Portal 登录用的 `/oauth2/callback`）
   2. **保存本地凭据文件（推荐）**：生成 Client Secret 后，在本地终端将纯值保存到仓库外受保护文件（权限 `700`/`600`，切勿提交到仓库）：
      ```bash
      mkdir -p -m 700 ~/.cetirun-v0.2.4/github-oauth
      printf '%s' '<your-client-id>' > ~/.cetirun-v0.2.4/github-oauth/client-id
      printf '%s' '<your-client-secret>' > ~/.cetirun-v0.2.4/github-oauth/client-secret
      chmod 600 ~/.cetirun-v0.2.4/github-oauth/client-id ~/.cetirun-v0.2.4/github-oauth/client-secret
      ```
   3. **方式一（使用 `install.sh` 自动创建 Secret 并部署，推荐）**：
      - 在私有 `config.env` 中设置 `ENABLE_GITHUB_OAUTH="true"`（若未预先创建步骤 2 的文件且未加 `--yes`，阶段 4 也会在终端提示交互输入并隐藏 `client-secret` 回显）。
      - 新装运行完整脚本即可；已有集群补装运行：
        ```bash
        bash setup/install.sh --config ~/.cetirun-v0.2.4/config.env --from-stage 4
        ```
      - 脚本阶段 4 会自动去换行并创建 `cetirun-credentials/github-oauth` Secret（如已存在则复用）并写入 `broker.values.providers.github`，阶段 5 执行 `make deploy` 生效，阶段 6 自动验收。
   4. **方式二（已有集群纯手工补装，不重跑脚本）**：
      - 创建 Secret：
        ```bash
        KUBECONFIG=~/.cetirun-v0.2.4/kubeconfig \
          kubectl -n cetirun-credentials create secret generic github-oauth \
          --from-file=client-id=~/.cetirun-v0.2.4/github-oauth/client-id \
          --from-file=client-secret=~/.cetirun-v0.2.4/github-oauth/client-secret
        ```
      - 在 `~/.cetirun-v0.2.4/environment.yaml` 的 `broker.values` 下合并（保留已有 `tls` 配置）：
        ```yaml
        broker:
          values:
            providers:
              github:
                credentialsSecretName: github-oauth
                clientIDKey: client-id
                clientSecretKey: client-secret
        ```
      - 在 `v0.2.4` worktree 中先运行离线 `make deploy-plan`，确认无误后运行 `make deploy`：
        ```bash
        make -C ../cetirun-v0.2.4 deploy-plan DEPLOY_CONFIG=~/.cetirun-v0.2.4/environment.yaml
        make -C ../cetirun-v0.2.4 deploy DEPLOY_CONFIG=~/.cetirun-v0.2.4/environment.yaml
        ```
   - 如需按仓库细粒度授权（Contents / PR / Issues），请参考 [github-app.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/github-app.md) 配置 Shared GitHub App。

---

## 关于共享 Skills 存储（可选）

### 1. 不安装共享存储会影响使用吗？

**不会影响核心和个人 skill 功能**（详见 [skills.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/skills.md) 与 [storage.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/storage.md)）：

- **无需共享存储、照常可用的功能**：
  - **平台内置 skills**：`connected-services`（连接 Azure/GitHub/Google 等）、`cetirun-memory`（记忆）以及 CetiAdmin 自带的 `cetiadmin` skill；
  - **个人自定义 skills**：每个 Agent 自己的 HOME 目录（`$HOME/.agents/skills`）可写并保存在各自的 Azure Disk HOME PVC 中，重启后持久化；
  - **npm 安装的 skills**：写入各自 Agent 的 `/home/vibe/.cetirun/skills/npm`，与共享 NFS 卷相互独立。
- **仅以下“管理员集中分发”场景需要 Blob NFS 存储**：
  - **全局只读共享 skills（`sharedSkills`）**：管理员将 `<skill>/SKILL.md` 发布到同一个 Blob NFS 容器，所有标准 Agent 自动只读挂载到 `/home/vibe/.aks/skills`；
  - **Team Skill Marketplace（`skillMarketplace`）**：策略绑定 Team 从 Git 仓库同步审核通过的 skills，并发布到专用私有 Blob NFS 容器供 Team 内所有 Agent 加载。

因此，如果是个人使用、测试或各自管理 Agent 的 skills，保持默认 `ENABLE_SHARED_SKILLS="false"` 即可，可省去 `Premium_LRS` BlockBlobStorage 费用。

### 2. 如何启用或给已有集群补装共享 Skills 存储？

- **方式一（使用本自动化脚本）**：在私有 `config.env` 中设置：
  ```bash
  ENABLE_SHARED_SKILLS="true"
  SHARED_SKILLS_STORAGE_ACCOUNT=""        # 留空自动生成全局唯一小写名称
  SHARED_SKILLS_CONTAINER="aks-skills"
  SHARED_SKILLS_STORAGE_CLASS="azureblob-nfs-premium"
  ```
  新装运行完整脚本即可；已有集群补装可运行 `bash setup/install.sh --config <私有config.env> --from-stage 3`（阶段 3 部署存储，阶段 4 写入 `environment.yaml` 的 `sharedSkills` 块，阶段 5 重新执行 `make deploy`）。
- **方式二（手动 3 步补装）**：
  1. 在仓库外编写 `storage.bicepparam`（`using` 指向 `infra/storage/main.bicep` 的相对路径，指定 `location`、`storageAccountName`、`containerName`），运行 [infra/storage/deploy.sh](https://github.com/Azure/cetirun/blob/v0.2.4/infra/storage/deploy.sh)（默认模式会向 AKS 节点子网写入 `--service-endpoints Microsoft.Storage`，可能覆盖子网原有无关服务终结点）；
  2. 在私有 `environment.yaml` 中补充 `sharedSkills` 块（`storageClassName`、`resourceGroup`、`storageAccount`、`containerName`、`protocol: nfs`）；
  3. 先执行 `make deploy-plan` 检查，再运行 `make deploy` 更新平台。
- **订阅策略提示**：若订阅策略禁止存储账户开启公网访问，需先准备 `privatelink.blob.core.windows.net` Private DNS Zone 并关联到 AKS VNet，然后在执行 `infra/storage/deploy.sh` 时传入 `PRIVATE_ENDPOINT_SUBNET_ID`、`PRIVATE_DNS_ZONE_ID` 与 `PUBLIC_NETWORK_ACCESS=Disabled`（见 [storage.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/storage.md)）。

---

## 安装后访问方式

### `<domain>` 是什么以及如何获取？

`<domain>` 是 AKS 外部 Istio Ingress Gateway 的公网访问域名，由 `config.env` 中的 `DNS_MODE` 在阶段 3 确定：

- **`DNS_MODE="azure-public-ip"`（默认）**：脚本在阶段 3 为外部 Istio Ingress 的 Azure 公网 IP 自动绑定 DNS 标签 `PUBLIC_IP_DNS_LABEL`（未填写时默认为 `<CLUSTER_NAME>-cr`），生成形如 **`<PUBLIC_IP_DNS_LABEL>.<AZURE_LOCATION>.cloudapp.azure.com`** 的域名（例如 `akscetirun01-example.westus2.cloudapp.azure.com`），无需自购域名。
- **`DNS_MODE="custom"`**：直接使用 `config.env` 中填写的 `CUSTOM_DOMAIN`（例如 `portal.example.com`），需自行在 DNS 服务商处将 A 记录指向外部 Istio Ingress 的公网 IP。

阶段 6 验收结束时会直接输出完整的 `Portal URL` 和 `CetiAdmin URL`；你也可以随时通过以下命令查看当前集群的实际 `<domain>`：

```bash
jq -r '.domain' ~/.cetirun-v0.2.4/stage3-outputs.json
```

> 若使用 `TLS_MODE="selfsigned"`，首次在浏览器打开时会提示自签名证书不受信任，属测试模式预期行为。

### 访问入口

- **CetiRun Portal**：`https://<domain>/`（使用已加入 `cetirun-<CLUSTER_NAME>-users` 组的 Microsoft Entra 账号 SSO 登录）。
- **CetiAdmin（Hermes Webapp）**：
  - 推荐：登录 Portal 后进入 **Admin → CetiAdmin**，点击 **Agent UI** 自动免密登录；
  - 直接打开 `https://<domain>/ui/cetiadmin/` 时：用户名为 `cetirun`，密码在 Portal 的 **Admin → CetiAdmin → Overview** 复制，或在本地终端读取 `cetirun-cetiadmin/gateway-token` 的 `API_SERVER_KEY` 字段：
    ```bash
    KUBECONFIG=~/.cetirun-v0.2.4/kubeconfig \
      kubectl get secret gateway-token -n cetirun-cetiadmin \
      -o jsonpath='{.data.API_SERVER_KEY}' | base64 -d; echo
    ```
---

## 背景说明

### 1. 为什么不能只运行 `make deploy`？

本自动化脚本的第 5 阶段**最终就是调用仓库根目录的 `make deploy`**（`make` 在这里作为通用任务运行器，通过根 [Makefile](https://github.com/Azure/cetirun/blob/v0.2.4/Makefile) 调用 Shell/Python/Helm/kubectl，而非 C/C++ 编译）。

之所以前面还需要多个准备阶段，是因为 CetiRun 官方刻意将 **`make deploy` 的职责限定为“往已准备好的 AKS 上安装/升级三个 Helm release”**，它**不会创建**集群外部的云资源和身份依赖（详见 [install-checklist.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/install-checklist.md)）：

- 不创建 AKS 集群和 Azure Data Explorer（ADX）；
- 不创建 Microsoft Entra 应用、安全组、Agent Identity Blueprint 和 Workload Identity 联合凭据；
- 不创建 Key Vault、加密密钥及其 Private Endpoint；
- 不签发 Sandbox Admission 和 Broker/MCP 的内部 mTLS 证书与 Secret；
- 不配置 Foundry 模型认证的 Service Principal 与 AI Gateway Secret。

在企业生产环境中，基础设施（AKS/网络）、目录身份（Entra）、密钥/PKI（Key Vault/证书）与平台运维通常由不同团队分别审批准备，最后才交由平台团队执行 `make deploy`。而在单人或测试环境中全套自建会非常繁琐，因此 [install.sh](https://github.com/oxcp/ainotes/blob/dev/cetirun-lab/setup/install.sh) 将这些前置步骤与 `make deploy` 串成了一条可重复运行的完整流程。

### 2. 原仓库中已经提供了哪些工具/脚本，哪些需要本脚本补齐？

| 类别 | 包含内容 | 原仓库路径 / 状态 |
| --- | --- | --- |
| **原仓库已有现成脚本（3 段）** | AKS + ADX 集群部署 | [infra/cluster/deploy.sh](https://github.com/Azure/cetirun/blob/v0.2.4/infra/cluster/deploy.sh) + [infra/cluster/main.bicep](https://github.com/Azure/cetirun/blob/v0.2.4/infra/cluster/main.bicep)（不自带 `.bicepparam`，不自动赋 `AKS RBAC Cluster Admin` 或关闭 ADX 自动停止） |
| | 共享 Skills Blob NFS 存储（可选） | [infra/storage/deploy.sh](https://github.com/Azure/cetirun/blob/v0.2.4/infra/storage/deploy.sh) + [infra/storage/main.bicep](https://github.com/Azure/cetirun/blob/v0.2.4/infra/storage/main.bicep) |
| | 平台 3 个 Helm release + 可选 `publicTLS` | 根目录 `make deploy`（[Makefile](https://github.com/Azure/cetirun/blob/v0.2.4/Makefile) → [scripts/cetirun-platform-deploy.sh](https://github.com/Azure/cetirun/blob/v0.2.4/scripts/cetirun-platform-deploy.sh)） |
| **原仓库仅提供文档手工命令示例（无脚本）** | Portal Entra 应用、允许登录组、组分配、联合凭据与自签名 `cetirun-tls` | 见 [istio.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/istio.md) |
| | 加密托管身份、Key Vault、加密密钥、Broker/MCP mTLS 证书与 Secret | 见 [agent-identity.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/agent-identity.md) |
| | Agent Identity Blueprint、Principal、Authorization 应用与联合凭据 | 见 [entra-agent-identity.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/entra-agent-identity.md) |
| | `sandbox-home` StorageClass、Sandbox Admission CA/TLS 证书与 `sandbox-platform`（`platform.json`）平台注册 | 见 [policy-teams.md](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/operations/policy-teams.md) |
| | AI Gateway Secret 与 `environment.yaml` 拼装 | 仅提供占位符示例 [deployment-example.yaml](https://github.com/Azure/cetirun/blob/v0.2.4/app/cetirun-platform/ci/deployment-example.yaml) |
| **本脚本额外补齐的实战适配** | 订阅策略禁用 Key Vault 公网访问时的 ARM 控制面建密钥 + Private Endpoint + `privatelink.vaultcore.azure.net` Private DNS Zone；Foundry 关闭 API Key 时的 Entra ID Service Principal 认证与 RBAC 赋权；区域 VM 可用区限制自动检测（`AvailabilityZones = []`）；ADX 自动启动与关闭 `enableAutoStop` | 已全部集成在 [install.sh](https://github.com/oxcp/ainotes/blob/dev/cetirun-lab/setup/install.sh) |

