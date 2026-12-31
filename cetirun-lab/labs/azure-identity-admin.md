# 实验 9｜管理员配置 Azure Agent Identity

[返回学员实验](./azure-identity.md) · [返回课程](../README.md)

本指南面向平台、Entra 和 Azure 资源管理员，为实验 9 准备**独立 Azure 访问**：Agent 用自己的 Entra Agent Identity 调用 ARM，资源权限由该身份的 Azure RBAC 决定。这里不配置学员个人身份的委托访问，也不把 Azure 权限授给共享 Blueprint 或 Broker。

步骤以本课程 [实验 0](./install.md) 的 `v0.2.4` 和 `setup/install.sh`、`make deploy` 路径为准。若使用不同版本、直接 Helm 安装或不同命名空间，先对照该版本官方文档和实际部署调整，不要把本指南的值直接覆盖现有 release。新安装会创建云资源并产生费用；配置阶段会修改 Entra、Azure RBAC 和集群资源。

## 0. 确定负责人和部署状态

| 负责人 | 本指南中的工作 |
| --- | --- |
| 平台管理员 | 管理 AKS、私有 kubeconfig、安装脚本、证书、配置和部署 |
| Entra 管理员 | 核验租户可用性、Blueprint、联合凭据、Graph 权限及 consent，并执行生命周期预检 |
| Azure 资源所有者 | 为每个实验 Agent 的 Principal ID 授予、撤销实验资源组的 Reader |

准备 Linux/WSL Bash、Azure CLI、`kubectl`、Helm 3、`jq`、Python 3 和 OpenSSL 3；完整安装权限与工具见[安装指南](../setup/README.md)。不要在 Agent Terminal 中运行本指南的管理命令。

1. 确认安装目标是实验订阅、租户、集群及 Portal 域名；确认 Azure 资源创建、集群管理、Entra 对象和角色分配分别由有权人员执行。Entra 目录角色不等于 Azure 订阅权限。
2. 如果实验 0 已完成，**不要重新创建** Blueprint、Key Vault、CA 或 release。从第 1 节读取现有状态，缺项由负责人按对应步骤修复；先评估现有 Agent 和连接，不要用示例覆盖配置。
3. 如果是新安装，先按[实验 0 第 1–2 节](./install.md)准备官方 `v0.2.4` 源码、私有配置及订阅。部署前与 Entra 团队约定第 2 节的生命周期预检。可在上游源码根目录分阶段运行脚本：

   ```bash
   cfg="$HOME/.cetirun-v0.2.4/config.env"

   bash setup/install.sh --config "$cfg" --only-stage 0
   bash setup/install.sh --config "$cfg" --only-stage 1
   bash setup/install.sh --config "$cfg" --only-stage 2
   bash setup/install.sh --config "$cfg" --only-stage 3
   ```

   阶段 0–1 做准备和预检；阶段 2 创建集群、ADX 等 Azure 资源，阶段 3 创建身份、密钥和证书等资源，均应先核对脚本的目标与确认提示。若组织要求先完成预检才能部署，完成第 1–5 节后才继续阶段 4–6。脚本的阶段 3 会对部分创建命令忽略错误；**阶段完成不是授权和联合凭据验收通过**。

`make deploy` 同时要求 Operator 身份生命周期和 Broker 的 Microsoft delegated 模式，即使实验 9 只使用独立 Azure。不能为了本实验在 `make deploy` 的环境文件中关闭它们；Authorization 应用及其基础 consent 仍须准备，但不需要为此实验授予下游 Graph 或 ARM 的委托权限。

## 1. 核对租户、集群与现有标识

以下只读取信息。私有目录若在配置中改过，替换为实际路径。不要将输出、配置、Secret、令牌或证书私钥公开分享。

```bash
private_dir="$HOME/.cetirun-v0.2.4"
export KUBECONFIG="$private_dir/kubeconfig"

test -r "$private_dir/stage3-outputs.json"
test -r "$KUBECONFIG"
az account show --query '{subscription:id,tenant:tenantId}' --output table
kubectl config current-context

jq '{subscriptionId,tenantId,domain,portalClientId,blueprintClientId,
     authorizationClientId,encryptionClientId,vaultName,keyVaultKeyUrl}' \
  "$private_dir/stage3-outputs.json"
```

将输出的订阅和租户与部署目标对照。`az ad` / `az rest` 使用 Azure CLI 当前活动订阅的租户，即使其他命令指定 `--subscription` 也不改变其租户；不一致时在独立 Azure CLI 配置目录中登录目标租户并选择目标订阅后再继续。`current-context` 还须与私有 `environment.yaml` 的 `target` 和实际集群相符。

将 `stage3-outputs.json` 中的值记录到受保护的部署记录。`portalClientId` 是登录应用，`blueprintClientId` 是 Blueprint 的应用 client ID，`authorizationClientId` 是单独的委托授权应用；三者不能互换。每个 Agent 创建后才有自己的 Principal **object ID**。

下面几节在同一个 Bash 会话执行。替换 AKS 资源组和集群名；默认加密身份名由安装脚本创建，若实际不同请调整：

```bash
subscription_id="$(jq -er '.subscriptionId' "$private_dir/stage3-outputs.json")"
tenant_id="$(jq -er '.tenantId' "$private_dir/stage3-outputs.json")"
blueprint_client_id="$(jq -er '.blueprintClientId' "$private_dir/stage3-outputs.json")"
authorization_client_id="$(jq -er '.authorizationClientId' "$private_dir/stage3-outputs.json")"
aks_resource_group="<AKS 资源组>"
aks_name="<AKS 集群名>"
identity_resource_group="<加密身份所在资源组>"
encryption_identity="cetirun-broker-encryption"

az aks show \
  --subscription "$subscription_id" \
  --resource-group "$aks_resource_group" \
  --name "$aks_name" \
  --query '{issuer:oidcIssuerProfile.issuerUrl,workloadIdentity:securityProfile.workloadIdentity.enabled}' \
  --output yaml
```

确认 OIDC issuer 非空、Workload Identity 已启用。若未启用，由 AKS 管理员按[官方步骤](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/#federate-the-aks-workloads-to-the-blueprint)评估并启用；不要自行更换集群或默认 kubeconfig。

## 2. 验证 Blueprint、联合凭据和生命周期权限

1. Entra 管理员在 **Microsoft Entra admin center (https://entra.microsoft.com/) → Entra ID → Agents → Agent blueprints** 找到部署的 Blueprint，核对 client ID、sponsor、owner 和对应的 Blueprint principal。若没有 Blueprint，按[官方创建步骤](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/#create-and-govern-the-blueprint)创建并记录 application object ID 和 client ID；向导创建的 principal 也要核对。不要仅凭同名对象推断它就是当前部署使用的对象。
2. 读取以下三个对象上的联合凭据（只读）：

   ```bash
   az ad app federated-credential list \
     --id "$blueprint_client_id" \
     --query '[].{name:name,issuer:issuer,subject:subject,audiences:audiences}' \
     --output json

   az ad app federated-credential list \
     --id "$authorization_client_id" \
     --query '[].{name:name,issuer:issuer,subject:subject,audiences:audiences}' \
     --output json

   az identity federated-credential list \
     --subscription "$subscription_id" \
     --resource-group "$identity_resource_group" \
     --identity-name "$encryption_identity" \
     --query '[].{name:name,issuer:issuer,subject:subject,audiences:audiences}' \
     --output json
   ```

   每条 issuer 必须与第 1 节 AKS 返回的值**完全相同**（包括末尾 `/`），audience 为 `api://AzureADTokenExchange`：

   | 凭据所在对象 | 默认名称 | 精确 subject |
   | --- | --- | --- |
   | Blueprint | `cetirun-operator` | `system:serviceaccount:cetirun-system:cetirun-operator-controller-manager` |
   | Blueprint | `cetirun-broker-blueprint` | `system:serviceaccount:cetirun-credentials:cetirun-agent-broker` |
   | Authorization 应用 | `cetirun-broker-authorization` | `system:serviceaccount:cetirun-credentials:cetirun-agent-broker` |
   | 加密托管身份 | `cetirun-broker` | `system:serviceaccount:cetirun-credentials:cetirun-agent-broker` |

   名称供辨认，实际信任取决于 issuer、subject 和 audience。缺失时由对象所有者按[官方 Blueprint 联合身份步骤](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/#federate-the-aks-workloads-to-the-blueprint)及[加密身份步骤](https://azure.github.io/cetirun/docs/operations/agent-identity/#2-create-the-encryption-foundation)单独补建；冲突时先核对现有对象，不要盲目重复创建或删除。
3. **Entra 管理员执行生命周期预检**：在租户批准的隔离测试环境中，让已配置联合身份的 **Blueprint principal** 使用实际的应用身份和租户权限，而不是用管理员个人的 Graph 权限替代，依次验证：
   - 经 `POST /v1.0/servicePrincipals/microsoft.graph.agentIdentity` 创建一个带有效 sponsor、实验唯一名称及该 Blueprint client ID 的临时 Agent Identity，记录 object ID；
   - 经通用 `/v1.0/servicePrincipals/<object-id>` 读取该对象；再按其唯一名称过滤通用 `/v1.0/servicePrincipals` 列表，确认能定位同一对象；
   - 经通用 `/v1.0/servicePrincipals/<object-id>` 删除该临时对象，并确认不再可读取。测试对象必须可识别且不得是已有 Agent 的身份。

   由 Entra 团队使用组织批准的 Blueprint 联合身份测试客户端执行上述调用；本课程安装脚本不提供该预检客户端。尚无可用测试客户端时，不要把管理员的 Graph 令牌当作 Blueprint 令牌，也不要把部署成功当作预检结果。记录每一步的调用方、状态码、已审批权限与清理结果；不能只验证 typed API。按[官方生命周期预检](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/#current-lifecycle-permission-preflight)由 Entra 团队选择并验证最小权限。通用删除的 `Application.ReadWrite.OwnedBy` 有所有权限制，不能假设创建子身份后就满足；也不要用目录级权限掩盖失败。
4. 任何创建、读取、查找或删除未通过，**停止实验 9 的身份创建**并交给 Entra 团队处理。`make deploy` 不能关闭生命周期；若平台已部署，在预检完成前将各 Agent Policy 的 **Agent Identity** 设为 **Disabled**，并告知无策略或无 Team 的用户不要选择 Agent Identity。不得把 `make deploy-plan` 或部署成功当作权限预检通过。

## 3. 核验加密、证书和网络

1. 核对 `stage3-outputs.json` 中 `keyVaultKeyUrl` 是指向 Key Vault **key** 的无版本 URL，且 `encryptionClientId` 是 Broker 加密托管身份的 client ID。资源所有者核验该身份的 principal ID 对目标 key 有 `Key Vault Crypto Service Encryption User` 角色，Key Vault 密钥启用且允许 `wrapKey` / `unwrapKey`；如有旧连接或备份，保留其依赖的旧密钥版本。
2. 检查证书 Secret **名称是否存在**，不要输出 Secret 内容：

   ```bash
   kubectl get secret broker-tls -n cetirun-credentials -o name
   kubectl get secret connections-mcp-tls -n cetirun-system -o name
   kubectl get secret broker-client-tls -n cetirun-system -o name
   kubectl get secret connections-mcp-ca -n cetirun-system -o name
   ```

   平台管理员还须核对证书未过期、链与私钥匹配：Broker 服务端 DNS 为 `cetirun-agent-broker.cetirun-credentials.svc.cluster.local`；MCP 服务端 DNS 为 `cetirun-connections-mcp.cetirun-system.svc.cluster.local`；MCP 客户端证书有 `clientAuth` 和唯一 URI SAN `spiffe://cluster.local/ns/cetirun-system/sa/cetirun-connections-mcp`。相应服务端证书使用 `serverAuth`；CA 证书及叶证书须满足 SKI/AKI 等严格校验。Secret 存在不代表证书有效。安装脚本的证书文件位于私有目录的 `identity-tls`；缺失或需要轮换时，按[官方 TLS 步骤](https://azure.github.io/cetirun/docs/operations/agent-identity/#3-prepare-namespaces-and-tls)和组织 PKI 流程处理，切勿覆盖共享 CA。
3. 核对 `cetirun-system` 和 `cetirun-credentials` 的 Istio revision、边车及服务账号；Broker 可访问 Kubernetes、Entra、Key Vault，MCP 可访问 Broker 和 `management.azure.com`，DNS 和网络策略也允许这些路径。私网 Key Vault 还要核验 AKS 网络和私有 DNS。Broker/MCP 不应直接暴露到公网；ServiceEntry 本身不代表网络策略已放行。

## 4. 核验 Authorization 应用和 consent

这一步是 `make deploy` 的基础要求，不代表实验 9 使用委托 Azure 身份：

1. Entra 管理员检查 `authorizationClientId` 对应的单租户 Web 应用及其 service principal；Web redirect URI 必须是 `https://<实际 Portal 域名>/api/v1/connections/callback`，不是 Portal 登录使用的 `/oauth2/callback`。第 2 节的 Broker-to-Authorization 联合凭据也必须存在。
2. 在 Blueprint 的 **Expose an API** 中核对 `api://<blueprint-client-id>` 和已启用的委托 scope `access_agent`。在 Authorization 应用的 **API permissions** 中检查该 scope；按租户策略完成对它以及 `openid profile offline_access` 的必要 consent。若使用全租户管理员同意，还需分别核验 Authorization principal 到 Blueprint principal、到 Microsoft Graph principal 的授权记录。
3. 若缺少以上配置，按[官方委托配置的第 1–4 步](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/#add-microsoft-delegated-access-when-needed)逐项补齐，注意保留已有 scope 和 consent；不要用示例 PATCH 覆盖现有应用配置。安装脚本只在部分新建路径添加 `access_agent`，且并未证明各项 consent 生效。
4. 本实验使用独立 Azure，不要求对 Blueprint 添加下游 `user_impersonation` 或 Graph 委托权限。仅当另有获批的个人委托场景时，按官方第 5 步另行配置和验收。

## 5. 检查配置并部署

1. 若为新安装且已完成预检，在上游源码根目录运行阶段 4。它会准备模型配置、创建相关 Secret、生成私有 `environment.yaml` 并运行离线 plan：

   ```bash
   bash setup/install.sh --config "$cfg" --only-stage 4
   ```

   已有部署不要为生成配置重跑阶段 4：它会重新生成 `environment.yaml`，可能覆盖人工变更。
2. 在私有 `environment.yaml` 中核对 `identity.tenantId`、`portalClientId`、`blueprintClientId`、`authorizationClientId`、`encryptionClientId`、`keyVaultKeyUrl` 与第 1 节结果一致；核对 `platform.values.cetirun-operator.azure.clientId` 为 Blueprint client ID，除非已有其他经审查的 Operator 集成要求另一个身份。也要核对第 3 节的四个 TLS Secret 名称与对应配置一致。
3. 独立 Azure 必须启用：检查 `broker.values.identityModes.azureAgent.enabled` 不是 `false`；未设置时，`v0.2.4` 默认启用。`make deploy` 会从 `identity` 和 `domain` 派生组件配置，**不要**把官方 direct-Helm 示例中关闭 delegated 模式的 overlay 用到此环境文件。
4. 新安装核对无误后运行阶段 5–6：

   ```bash
   bash setup/install.sh --config "$cfg" --only-stage 5
   bash setup/install.sh --config "$cfg" --only-stage 6
   ```

   阶段 5 安装或升级 release、写入集群；阶段 6 验收。已有部署若需修改，由平台管理员合并经过审查的变更，在**实际发布版本的 worktree**先执行 `make deploy-plan DEPLOY_CONFIG="<私有 environment.yaml 绝对路径>"`，再按变更流程执行同一路径的 `make deploy`。
5. 部署后检查 rollout，名称按实际 release 调整：

   ```bash
   kubectl rollout status deployment/cetirun-agent-broker -n cetirun-credentials
   kubectl rollout status deployment/cetirun-connections-mcp -n cetirun-system
   kubectl rollout status deployment/cetirun-operator -n cetirun-system
   kubectl rollout status deployment/cetirun-portal -n cetirun-system
   ```

   离线 plan 只验证配置和渲染；rollout 也不验证 Graph 生命周期、Key Vault 解密或真实 ARM 授权，仍须完成后续联调。

## 6. 若使用策略绑定的 Team

标准 Agent 不需要本节的 Sandbox 注册。若学员选用策略绑定 Team：

1. 平台管理员确认已按 [Policy-bound Teams](https://azure.github.io/cetirun/docs/operations/policy-teams/)启用 Sandbox 执行。安装脚本默认 `ENABLE_SANDBOX_EXECUTION="true"`，阶段 5 会配置 Sandbox 平台及原生连接；若安装时关闭，则不能只在 Portal 勾选来替代平台准备。
2. 在私有部署配置中核对 `platform.values.cetirun-operator.connectionsMCP.nativeEnabled: true`，以及 `platform.values.cetirun-connections-mcp.nativeSandbox.enabled: true`、`operatorNamespace: cetirun-system`、`peerUID: connections-mcp`。在 `cetirun-system/sandbox-platform` 的 `platform.json` 中核对 `topology.peers` 中 MCP peer 的 UID 和 Service 全部 ClusterIP 与当前 `cetirun-connections-mcp` 一致；不要只检查 ConfigMap 存在。若配置缺失或 Service 重建，按[官方 Sandbox connections 步骤](https://azure.github.io/cetirun/docs/operations/agent-identity/#enable-agent-connections-for-sandbox-agents)协调更新并核验受影响 Agent，勿直接覆盖其他 peer。
3. Portal 管理员进入 **Admin → Agent policies**，为实验专用策略将 **Agent Identity** 设为 **Optional**，确认允许 Hermes 及相应模型；再在 **Admin → Teams** 让实验 Team 关联该策略和已就绪的 Sandbox。修改前核对现有 Agent 与配置协调要求。`Required` 还会影响已有 Agent，不能作为本实验的默认选择。Team 策略不是用户间的访问边界。
4. 创建测试 Agent 后还要核对 `CredentialPolicyReady`；`PolicyApplied` 或 Portal 中可见 **Identities** 并不能证明 Sandbox 内的连接实际可用。单次启动生命周期的 Sandbox Agent 不获得此连接配置。

## 7. 联调、交付与清理

1. 在生命周期预检通过后，用测试学员账号在 Portal 创建一个 **Enable Microsoft Entra Agent Identity** 已开启的 Hermes Agent。等待 **Status → Conditions → AgentIdentityReady=True**；策略绑定 Team 还须检查 `CredentialPolicyReady`。如果身份未就绪，记录 Reason 后查阅[官方排障](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/#troubleshoot-agent-identity)。
2. 按[学员实验第 1–3 节](./azure-identity.md)添加 Azure 连接，由资源所有者将 **Reader** 仅授予测试资源组内该 Agent 的 Principal ID，然后从 Agent 发起实际 ARM 只读请求，并和 Azure Portal、工具记录对照。`Allow access` 本身不会创建 Azure RBAC；没有这次调用就不能宣称端到端通过。
3. 测试移除 Azure 连接后不再能发出新请求，再由资源所有者撤销**本次新建**的资源组角色分配。保存授权和清理记录，不删除其他主体或已有授权。交付给学员的只有 Portal 地址、允许使用的 Team、测试订阅/资源组及联系渠道，不包括凭据。
4. 删除专用测试 Agent 后，核对身份生命周期清理完成。先处理所有 Agent、授权、连接及备份，再按[官方退役顺序](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/#verify-operate-and-remove)处理共享身份；不要先删 Blueprint、FIC、Key Vault 或 CA，否则可能使身份或加密连接无法清理、恢复。

参考：[Prepare Agent connections](https://azure.github.io/cetirun/docs/operations/agent-identity/) · [Prepare Microsoft Entra Agent Identity](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/) · [Agent Connections and Identity](https://azure.github.io/cetirun/docs/guides/agent-identity/)
