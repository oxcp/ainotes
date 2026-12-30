# 实验 5｜暂停后，交接单还在吗？

[返回课程](../README.md) · [上一步：个人 Skill 与记忆](./skills.md)

以下操作会中断正在运行的任务，请只使用自己的实验 Agent。

1. 在 **Terminal** 生成校验清单，记录输出的两个摘要：

   ```bash
   cd "$HOME"
   sha256sum cetirun-lab/handoff-b.md \
     .hermes/skills/lab-handoff/SKILL.md | tee cetirun-lab/checksums.txt
   ```

2. 关闭 Agent UI，回到 **My Agents**。观察实例仍是 `Ready`。在 **Overview → Usage** 记录本月预算和用量；若顶部有 **Usage**，按时间和模型查看请求分布。报表可能延迟或金额因舍入显示为零。
3. 点击 **Suspend Agent → Suspend**，等待 `Suspended`。此时实例不再响应消息，不能打开 Terminal，但 HOME 仍保留。
4. 点击 **Resume Agent** 并确认，等 `Ready` 后重新打开 **Terminal**。若使用了 GitHub Copilot 模型，暂停后还需重新登录 Copilot。

   ```bash
   cd "$HOME"
   sha256sum -c cetirun-lab/checksums.txt
   ```

5. **验收**：交接单和 Skill 都显示 `OK`。在 Agent UI 新建对话，发送 `请只读 ~/cetirun-lab/handoff-b.md，告诉接班人第一步应该检查什么。` 对照文件中的“下一步”，确认它读的是上一班的产物，而不是重新猜测。

## 实验 6｜选做：用内置 Skill 查询 GitHub

目标是区分**模型登录**和**外部服务授权**。此处不需要 GitHub Copilot 订阅，也不使用 Microsoft Entra Agent Identity。仅当管理员已配置 GitHub personal OAuth provider（OAuth App 和 Broker 凭据），且允许使用专用测试账号时执行；若页面没有 GitHub 选项，请联系管理员，不要自行添加凭据。

Personal OAuth 会以连接的 GitHub 用户身份调用，并请求宽泛的 `repo` scope；不能限制到单个仓库、分支或只读操作。组织的 OAuth App 限制和 SAML SSO 授权也可能阻止访问。以下只允许在组织批准的专用测试账号上操作；若组织不接受该权限范围，跳过本实验。提示词不是权限控制。

1. 在该 Agent 打开 **Identities → Add identity → GitHub → Other access methods → Personal account → Sign in to GitHub**。在 GitHub 弹窗中核对并使用专用测试账号，完成 OAuth 授权。
2. 授权完成后，向导会回到已验证的账号。检查账号正确，并检查 **GitHub REST API** 服务及其访问说明；确认允许后再选择 **Allow access**，把该连接绑定给这个 Agent。若取消向导，不会绑定到 Agent。切勿把令牌贴到聊天中。
3. 在 Agent UI 新建对话并发送：

   ```text
   请先读 connected-services 及其 GitHub 说明。只通过已连接的 GitHub 服务
   GET /user，查询当前授权账号，只在回答中返回 login 和 html_url。
   不查询仓库或其他账号，不写入，不用普通网页搜索替代。若不可用，请说明错误并停止。
   ```

4. 将返回的 `login` 和 `html_url` 与本次连接的 GitHub 账号及其主页对照，并在工具调用记录中确认通过 GitHub 连接执行了 `GET /user`。
5. 继续练习两个只读查询。选择组织允许用于实验的账号和仓库，避免展示敏感仓库名或提交信息。可以分别在新对话中发送：

   **列出我的仓库**

   ```text
   列出当前授权账号拥有的仓库，在回答中展示每个仓库的 full_name 和 html_url。
   如需分页，请继续读取各页；若未能读取全部，说明已返回的范围，不要声称列表完整。
   不访问仓库内容或修改任何内容，不用普通网页搜索替代；若不可用，请说明错误并停止。
   ```

   **查看指定分支的最近提交**：将 `<owner>`、`<repo-xxx>` 和 `<branch-xxx>` 替换为实际仓库所有者、仓库名和分支名。

   ```text
   列出 <repo-xxx> 的 <branch-xxx> 分支最近 3 次 commit，
   在回答中展示每次提交的 SHA、提交时间、提交说明首行和链接。
   如果不足 3 次，就展示实际数量；不要访问其他仓库或修改任何内容。
   不用普通网页搜索替代；若仓库或分支不可访问，请说明错误并停止，不要编造结果。
   ```

   在 GitHub 网页中分别对照账号的仓库列表和指定分支的提交历史，同时核对工具调用记录。若账号没有仓库或分支提交不足 3 次，以实际结果为准；若权限或组织策略阻止访问，记录错误，不要扩大授权来强行完成。

6. 清理时先在 **Identities** 对本 Agent 选择 **Remove access**。再到 **Connections** 检查此授权是否仍被其他 Agent 使用；只有无人使用时才移除专用连接。若不再需要 GitHub OAuth 授权，另到 GitHub **Settings → Applications → Authorized OAuth Apps** 撤销该 OAuth App 的授权。解绑或删除 Portal 中的连接都不会撤销 GitHub 侧的同意。

官方参考：[Authorize personal GitHub access](https://azure.github.io/cetirun/docs/guides/agent-identity/#authorize-personal-github-access) · [Register GitHub and Google providers](https://azure.github.io/cetirun/docs/operations/identity-providers/#github-personal-oauth) · [Get the authenticated user](https://docs.github.com/en/rest/users/users#get-the-authenticated-user) · [List repositories](https://docs.github.com/en/rest/repos/repos#list-repositories-for-the-authenticated-user) · [List commits](https://docs.github.com/en/rest/commits/commits#list-commits)

## 实验 7｜运营巡检：模型、预算与 Agent 状态

本练习只读自己的实验 Agent，不暂停、不重启、不改模型，也不需要集群权限。Portal 中的用量是 operator 最近一次从 AI Gateway 读取的结果，可能延迟约 10 分钟。

1. 在 **My Agents** 打开实验 Agent 的 **Overview**，记录当前阶段、默认模型，以及 **Usage** 中的本月花费和预算。没有显示用量时记为“未提供”，不要据此推断为零。
2. 在 **Overview → Models** 记录当前可用模型；若某个模型不可用，抄下 Portal 显示的原因。再打开 **Status**，查看 Conditions 中状态为 `False` 或 `Unknown` 的行及其 Reason。只记录必要信息，不复制租户标识、令牌、完整配置或日志。
3. 在 Agent UI 新建对话，把实际观察到的字段填入下列提示词，让 Agent 整理一段值班记录：

   ```text
   请只根据我提供的 Portal 观察结果整理巡检记录，不要声称你访问过 Portal。
   当前阶段：<填写>
   默认模型与可用模型：<填写>
   本月用量 / 预算：<填写，或“未提供”>
   False/Unknown Conditions 及 Reason：<填写，或“无”>
   将已观察事实、未知事项和一个只读的下一步检查分开写；缺项写“未知”，
   不要推测根因，也不要建议重启、改配置或扩大权限。
   ```

4. 对照 Portal 逐项核对记录。若状态是 **Ready** 但模型请求失败，区分“Agent 正在运行”和“模型可用/预算可用”；如果 Portal 显示 **Budget reached**，重启不会恢复模型调用，应把原因交给管理员处理。若 Agent 非 Ready 或存在失败的 Condition，把其 Reason 和 Message 通过组织批准的渠道交给管理员，不要公开粘贴完整输出。

**验收**：记录没有把未提供的用量写成零，没有把推测写成事实，并能指出至少一个待确认项或明确写“当前未发现异常”。

## 实验 8｜选做：管理员只读诊断 Agent

仅由有目标集群只读权限的管理员，在获准的管理终端执行。不要从 Agent Terminal 运行；以下命令不修改集群。若没有权限，跳过本节。

1. 从 Portal **Overview** 取得实验 Agent 的资源名，然后在管理终端查它报告的 namespace：

   ```bash
   agent="<实验 Agent 资源名>"
   namespace="$(kubectl get agents.cetirun.microsoft.com "$agent" \
     -o jsonpath='{.status.namespace}')"
   printf 'Agent: %s\nNamespace: %s\n' "$agent" "$namespace"
   ```

2. 读取条件状态和最近事件，再查看该 namespace 中的 Pod、PVC 与 StatefulSet：

   ```bash
   kubectl get agents.cetirun.microsoft.com "$agent" \
     -o jsonpath='{range .status.conditions[*]}{.type}{"\t"}{.status}{"\t"}{.reason}{"\t"}{.message}{"\n"}{end}'
   kubectl get events -n "$namespace" --sort-by=.lastTimestamp
   kubectl get pods,pvc,statefulset -n "$namespace"
   ```

3. 写下是否有 `False` / `Unknown` condition、Pod 是否 Ready、PVC 是否 Bound，以及事件中最相关的一条原因。注意：`Ready` 不代表 Ingress 一定可用；应单独查看 `IngressReady`。如果问题涉及入口、模型或身份，继续按官方排障页对应章节检查，不要仅凭 Pod Ready 宣称服务可用。

不要读取或输出 Secret，不要运行 `kubectl describe`、`logs` 或修改资源来“试修”；事件和 Condition message 也可能包含环境信息，只通过私有的运维渠道分享必要字段。

官方参考：[Operations 总览](https://azure.github.io/cetirun/docs/operations/) · [Administer Agents](https://azure.github.io/cetirun/docs/operations/agent-lifecycle/) · [Troubleshooting](https://azure.github.io/cetirun/docs/operations/troubleshooting/) · [Budgets and spend](https://azure.github.io/cetirun/docs/operations/budgets/) · [Troubleshoot your Agent](https://azure.github.io/cetirun/docs/guides/troubleshooting/)

## 课后清理

若继续选做[实验 9：Azure Identity](./azure-identity.md)，请先完成该实验及其授权清理，再按下表处置 Agent 和平台。

| 你的环境 | 操作 |
| --- | --- |
| 保留进度 | 保存文件，暂停 Agent。磁盘、集群等仍可能计费。 |
| 复用了已有实例 | 仅清理本次新增的样例文件、`lab-handoff` 目录和练习偏好，不删除整个实例。 |
| 专用实验 Agent | 先导出需要的报告，核对实例名，再在 **Overview → Delete Agent** 确认。删除不可撤销，HOME 和记忆都会丢失。 |
| 管理员自建平台 | 确认所有学员已完成，核查实验资源组清单和依赖后，在 Azure Portal 删除仅供本次实验使用的资源组。复查节点资源组、磁盘、ADX、网络和 DNS，清理本次专用的 Entra 应用、服务主体、组、身份及外部 Foundry 角色分配。勿删除共享模型、共享组或其他团队的资源。确认回收后按组织要求处置本地私有配置和证书。 |

官方参考：[生命周期](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/lifecycle.md) · [连接与身份](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/agent-identity.md) · [数据保留](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/data.md)
