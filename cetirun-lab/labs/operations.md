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

目标是区分**模型登录**和**外部服务授权**。此处不需要 GitHub Copilot 订阅。仅当管理员启用了 GitHub 个人 OAuth、且允许使用专用测试账号时执行。个人 OAuth 可能授予超出只读查询所需的权限，提示词不是权限控制；若范围不合适，跳过授权。

1. 打开该 Agent 的 **Identities → Add identity → GitHub → Other access methods → Personal account → Sign in to GitHub**。核对测试账号、授权范围和 GitHub REST API 服务，再选择 **Allow access**。切勿把令牌贴到聊天中。
2. 在 Agent UI 新建对话并发送：

   ```text
   请先读 connected-services 及其 GitHub 说明。只通过已连接的 GitHub 服务
   GET /repos/Azure/cetirun/releases/tags/v0.2.4，返回 tag_name、published_at 和 html_url。
   不访问其他仓库，不写入，不用普通网页搜索替代。若不可用，请说明错误并停止。
   ```

3. 对照[官方发布页](https://github.com/Azure/cetirun/releases/tag/v0.2.4)核验标签和时间，并在工具调用记录中确认走了连接服务。公开页面也能查到这些信息，仅答对标签不能证明使用了连接。
4. 在 **Identities** 解除本次 Agent 绑定。在 **Connections** 检查是否还有其他 Agent 依赖该连接，仅移除本次专用连接。若不再需要本次 OAuth 授权，在 GitHub **Settings → Applications → Authorized OAuth Apps** 单独撤销。移除本地绑定不会撤销外部同意。

## 课后清理

| 你的环境 | 操作 |
| --- | --- |
| 保留进度 | 保存文件，暂停 Agent。磁盘、集群等仍可能计费。 |
| 复用了已有实例 | 仅清理本次新增的样例文件、`lab-handoff` 目录和练习偏好，不删除整个实例。 |
| 专用实验 Agent | 先导出需要的报告，核对实例名，再在 **Overview → Delete Agent** 确认。删除不可撤销，HOME 和记忆都会丢失。 |
| 管理员自建平台 | 确认所有学员已完成，核查实验资源组清单和依赖后，在 Azure Portal 删除仅供本次实验使用的资源组。复查节点资源组、磁盘、ADX、网络和 DNS，清理本次专用的 Entra 应用、服务主体、组、身份及外部 Foundry 角色分配。勿删除共享模型、共享组或其他团队的资源。确认回收后按组织要求处置本地私有配置和证书。 |

官方参考：[生命周期](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/lifecycle.md) · [连接与身份](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/agent-identity.md) · [数据保留](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/data.md)
