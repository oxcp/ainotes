# 实验 9｜选做：用 Agent 身份巡检 Azure 资源

[返回课程](../README.md) · [实验 5–8：运行与排查](./operations.md)

用 Agent 自身的 Microsoft Entra Agent Identity 访问 Azure Resource Manager（ARM），查看一个实验资源组。与实验 6 的 GitHub 个人 OAuth 不同，独立 Azure 访问使用 Agent 自己的身份，不会回退使用学员的个人 Azure 凭据。Agent 只读取资源元数据；资源所有者需创建并在课后删除本次 RBAC 角色分配。

## 前提：管理员准备平台和实验资源组

- 平台与 Entra 管理员已按[实验 9 管理员配置指南](./azure-identity-admin.md)完成 Blueprint、工作负载联合身份、Broker、Connections MCP、网络与 Portal 配置，启用独立 Azure 访问，并完成身份生命周期权限预检。若 Agent 属于策略绑定的 Team，还需允许 Agent Identity 和 Sandbox connections。
- 讲师提供一个专用于实验的订阅 ID 和资源组名，资源组中最好有已知测试资源，并指定有权在该范围创建和删除 Azure RBAC 角色分配的资源所有者。角色分配会修改 Azure 权限；不要使用生产资源组。
- Agent 创建时已开启 **Enable Microsoft Entra Agent Identity**。若按实验 1 默认关闭，不能在之后通过 **Add identity** 补开。使用已启用身份的实验 Agent；若名额不足，请联系管理员，勿为此删除已有工作实例或其 HOME。

## 1. 确认身份并添加 Azure 连接

1. 在 **My Agents** 打开实验 Agent 的 **Status → Conditions**，确认 `AgentIdentityReady` 为 `True`。若不是，联系平台管理员处理；工作负载 `Ready` 不能替代身份就绪检查。
2. 打开 **Identities → Add identity → Azure**，选择默认的 **Agent identity** 方法，选择 Azure Resource Manager 服务，检查访问说明并点击 **Allow access**。回到 **Identities** 确认 Azure 连接已显示。
3. 展开 **Assign Azure permissions**，将显示的 **Principal ID** 通过组织批准的渠道交给资源所有者。它是该 Agent Identity 的对象 ID，不是 Blueprint、用户或应用的 client ID。

**Allow access 只把连接绑定到 Agent，不会创建 Azure RBAC 角色分配。** 不要将 Azure 登录令牌、客户端密钥或 kubeconfig 发送给 Agent。

## 2. 资源所有者授予实验资源组 Reader

资源所有者先核对订阅、资源组和 Principal ID，检查是否已有直接或继承的角色分配。新建身份通常没有权限；若已有权限，先评估实际范围，不要假设它仅能读取实验资源组。只在本次确需新授权时，使用 Azure Portal 的资源组 **Access control (IAM)** 添加 **Reader**，选择对应 Agent Identity，记录这次创建的角色分配 ID、范围和主体，便于精确清理。若无法在选择器中找到身份，可在资源所有者的管理终端用 Azure CLI 执行以下操作，不是在 Agent Terminal 中执行：

```bash
subscription_id="<实验订阅 ID>"
resource_group="<实验资源组名>"
agent_principal_id="<Agent Principal ID>"
scope="/subscriptions/$subscription_id/resourceGroups/$resource_group"
assignment_name="$(python3 -c 'import uuid; print(uuid.uuid4())')"

az role assignment create \
  --subscription "$subscription_id" \
  --assignee-object-id "$agent_principal_id" \
  --assignee-principal-type ServicePrincipal \
  --role Reader \
  --scope "$scope" \
  --name "$assignment_name" \
  --query id \
  --output tsv
```

保存成功返回的角色分配 ID；若创建失败，不要把已有分配当作本次创建。授权传播可能需要时间。**Reader 允许读取该范围内的管理平面资源信息，不等于允许读所有数据平面内容，也不是订阅级 Reader。** 不要把 Reader 授予共享 Blueprint 或 Broker 来代替 Agent 身份。

## 3. 在 Agent UI 做日常只读巡检

将占位符替换为讲师提供的实际值，在该 Agent 的 UI 中发送：

```text
请先读取 connected-services 的 Azure 说明，只通过已绑定的独立 Azure Agent identity
和 Azure Resource Manager 连接，查看订阅 <subscription-id> 的资源组 <resource-group>。
列出该资源组内的资源名称、类型和区域；如果有分页，请继续读取，
不能读完时说明范围。不要查询其他资源组、读取密钥或修改资源。
如果访问失败，请给出状态码和原因，不要使用其他身份，也不要编造结果。
```

再选择列表中一个获准查看的资源，把 `<resource-id>` 替换成它的完整资源 ID：

```text
只通过已绑定的 Azure Resource Manager 连接读取 <resource-id> 的管理平面信息，
展示资源名称、类型、区域，以及响应中有值的配置状态；没有报告的状态写“未知”。
不要读取密钥、访问资源数据或修改任何内容；失败时报告原因，不要猜测。
```

在 Azure Portal 的同一订阅和资源组中对照资源清单与所选资源的基本信息，并检查 Agent 工具记录是否使用了 Azure 连接。空资源组应返回空列表；列表不完整、权限不足或 API 不支持某个状态时，记录实际情况，不要将空结果当作故障或编造状态。资源清单和工具输出可能包含环境信息，只通过获准渠道分享。

**验收**：至少一个查询结果与 Azure Portal 一致，工具记录显示使用 Azure 连接；如果资源组为空，以空列表及调用记录验收。Agent 没有执行写操作，也没有把缺失信息说成事实。

| 现象 | 检查 |
| --- | --- |
| `AgentIdentityReady` 不是 `True` 或找不到 Azure 选项 | 联系平台管理员检查身份配置、团队策略和连接配置；不要改用个人令牌 |
| 返回 `403` 或授权失败 | 核对 Agent Principal ID、资源组范围、Reader 分配及传播；不要直接扩大到订阅级 |
| 连接成功但找不到资源 | 核对订阅、资源组、资源 ID 和分页；资源所有者在 Azure Portal 独立检查 |
| 看不到读取操作的 Activity Log | ARM 的许多 list/GET 不出现在 Activity Log；不能因此判断没有调用。通过工具记录与结果核验 |

## 4. 清理

先在 Agent 的 **Identities** 中对 Azure 连接选择 **Remove access**，它只移除该 Agent 的连接绑定，**不会撤销 Azure RBAC**。资源所有者按记录核对本实验新建角色分配的 ID、主体、角色和范围，再删除该单条分配；若使用了已有授权，则不要删除。使用 Azure Portal 的 **Access control (IAM) → Role assignments** 精确查找并移除，或在管理终端执行：

```bash
az role assignment delete \
  --subscription "<实验订阅 ID>" \
  --ids "<本实验新建的角色分配 ID>"
```

复查该分配已移除，并注意继承或其他已有授权可能仍有效。保留 Agent 时不必删除其身份；删除专用实验 Agent 前先导出需要的文件，删除会移除 HOME 和身份。新建 Agent 会获得新的 Principal ID，不能沿用旧身份的授权。

官方参考：[Prepare Microsoft Entra Agent Identity](https://azure.github.io/cetirun/docs/operations/entra-agent-identity/) · [Independent Azure access](https://azure.github.io/cetirun/docs/guides/agent-identity/#independent-azure-access) · [Azure RBAC 角色分配](https://learn.microsoft.com/en-us/cli/azure/role/assignment)
