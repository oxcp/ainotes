# 实验 1｜登录并创建 Hermes

[返回课程](../README.md) · [管理员安装](./install.md)

1. 打开管理员提供的 `https://<实际域名>/`，使用获准的 Microsoft Entra 账号登录。这里不是 Azure Portal，也不是 CetiRun 文档网站。
2. 在 **My Agents → New Agent** 中先选 **Team**（切换团队可能重置其他字段）。默认每人通常只有一个 Agent 名额；已有合适的实验实例可复用，不要为腾名额删除工作实例。
3. 按下表填写，点击 **Create Agent**。创建后无法自行修改名称、类型或模型来源。

| 字段 | 实验值 |
| --- | --- |
| Team | 讲师指定的团队；无限制时选 **(none)** |
| Agent Name | `oncall`。Portal 会加上账号别名，例如 `alice-oncall`，总长不超过 35 个字符 |
| Agent Type / Agent Image | **Hermes** / 留空，使用默认镜像 |
| Use shared models / Default model | 开启共享模型，选 **(automatic)** 或讲师指定的模型 |
| Use GitHub Copilot / Enable Microsoft Entra Agent Identity | 本实验均不需要，若可选则关闭；其他可选凭据留空 |

若计划选做[实验 9：Azure Identity](./azure-identity.md)，请先确认平台和团队策略满足该实验的前提，再在创建时开启 **Enable Microsoft Entra Agent Identity**。此身份只能在创建 Agent 时启用；不要为此删除已有工作实例。

4. 查看 `Pending → Provisioning → Ready`。点击实例，选侧栏 **Agent UI**，Portal 会自动登录 Hermes Webapp。入口会在当前标签页打开，建议另留一个 Portal 标签页用于 **Terminal**。
5. 发消息：`请只回复：值班助手已就绪。` 能收到模型回复才算完成；`Ready` 只说明实例已经运行。

| 卡在哪里 | 下一步 |
| --- | --- |
| 登录被拒绝 | 核对租户、允许组、别名和管理员同意；证书异常请联系管理员，不要跳过验证 |
| 没有可用模型或无法选 Hermes | 核对 Team 和平台共享模型配置；不要把模型密钥发给 Agent |
| `Failed` 或超过 10 分钟不变 | 在 **Status → Conditions** 找出等待原因，把脱敏后的原因发给管理员 |
| Webapp 会话过期或不回复 | 从 Portal 重新点 **Agent UI**；检查 **Overview → Models** 和 **Usage** 中的模型与预算状态 |

## 实验 2｜让 Agent 交付一份可以核查的报告

**先在该 Agent 的 Terminal 中执行**，不要在安装机器上执行。以下命令只使用模拟数据；重复执行会重写同名样例文件。

```bash
mkdir -p "$HOME/cetirun-lab"
cat > "$HOME/cetirun-lab/incident-a.log" <<'EOF'
09:00 UTC checkout release=v2
09:02 UTC checkout status=200 duration_ms=90
09:03 UTC checkout status=504 upstream=payment
09:04 UTC checkout status=504 upstream=payment
09:05 UTC checkout status=200 duration_ms=110
EOF
```

在 **Agent UI** 发送：

```text
只读取 ~/cetirun-lab/incident-a.log，按时间列出异常，计算样本中 504 占有状态码请求的比例。
区分直接证据和推测，给出一个只读排查建议。将结果写到 ~/cetirun-lab/report-a.md。
不要联网、改配置或执行修复。如果无法读写文件，请报告原因，不要编造结果。
```

如果出现工具审批，只批准上述样例读写。回 **Terminal** 独立核对：

```bash
cd "$HOME/cetirun-lab"
grep -c 'status=' incident-a.log
grep -c 'status=504' incident-a.log
cat report-a.md
```

**验收**：两个计数依次为 `4`、`2`，样本错误率为 `50%`，不是 `40%`。发布记录不是请求。两次异常指向 `payment`，但日志不能证明发布导致故障，也不能用最后一个成功请求断言完全恢复。若报告不符，请 Agent 引用原始行并重算。

官方参考：[创建首个 Agent](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/getting-started/first-instance.md) · [Portal 导览](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/guides/portal.md)

[下一步：把交接规则做成 Skill →](./skills.md)
