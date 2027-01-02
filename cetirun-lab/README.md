# CetiRun 动手实验：搭建一个能接班的值班助手

一条告警里同时出现了发布记录和超时错误。它们有因果关系吗？本实验用一组模拟日志，让 Agent 整理证据、写交接单，再把处理方法做成可复用的 Skill。最后暂停并恢复 Agent，看看下一班还能拿到什么。

**已有环境的学员从实验 1 开始**，只需浏览器、获准登录的 Microsoft Entra 账号和支持 Hermes、共享模型及 Terminal 的 CetiRun Portal。基础实验只需一个 Agent，不需要集群权限、个人模型密钥或共享 Skills 存储。[实验 9](./labs/azure-identity.md) 另需已配置的 Agent Identity 和资源组授权。

| 顺序 | 动手内容 | 预计时间 |
| --- | --- | --- |
| [实验 0](./labs/install.md) | 管理员用本目录的脚本安装、验收并开放登录 | 另计，取决于权限和资源供应 |
| [实验 1–2](./labs/first-agent.md) | 登录、创建 Hermes、分析模拟告警、核对文件 | 15 分钟 |
| [实验 3–4](./labs/skills.md) | 制作交接 Skill，用第二条告警验收；选做跨会话记忆 | 15 分钟 |
| [实验 5–7](./labs/operations.md) | 暂停与恢复、检查模型和预算；选做 GitHub 只读查询 | 15–25 分钟 |
| [实验 8](./labs/operations.md) | 管理员只读排查 Agent 状态、Pod 与存储 | 选做，10–15 分钟；需要集群只读权限 |
| [实验 9](./labs/azure-identity.md) | 用 Agent 的独立 Azure 身份查看实验资源组 | 选做，15–25 分钟；需要身份配置和资源组授权 |

## Web Slides：从认识到实践

打开 [CetiRun 中文 Web Slides](./slides/index.html) 即可学习，无需安装依赖或启动服务，课件本身可离线浏览。内容覆盖产品定位、架构与隔离、Agent 使用、Skill 与 Memory、模型网关与预算、GitHub / Azure 身份、管理员安装配置、日常运维，以及实验 0–9 的验收方法。安装示例以 `v0.2.4` 为基线，各页附有讲师备注和原始资料链接；外部资料需联网。

使用 `←` / `→` 翻页、`O` 打开可搜索目录、`N` 切换备注、`F` 全屏；支持明暗主题、手机滑动和 `#/页面标识` 定位。顶部“打印 / PDF”输出全部幻灯片、题目解析与备注；长页可能跨打印页。配套实验链接指向本仓库 Markdown，可在编辑器或 GitHub 中阅读。

## CetiRun 解决什么问题

在笔记本上运行 Agent 时，关机可能中断任务，每个人还得分别管理模型凭据和文件。CetiRun 是部署在组织自有 Azure 订阅、运行于 AKS 的开源 Agent 运行时。管理员维护平台，用户通过 Portal 管理自己的长期运行实例。**关闭浏览器不等于停止 Agent；长期运行也不等于自动监听告警。** 本实验手动送入事件，不接生产系统。

```mermaid
flowchart LR
    U[用户] -->|Entra 登录| P[Portal]
    P -->|创建 Agent| O[Operator]
    O -->|创建与维护| A[隔离环境中的 Hermes]
    U -->|Agent UI / Terminal| A
    A --> H[持久化 HOME]
    A --> G[AI Gateway]
    G --> M[共享模型]
    A -.按授权访问.-> B[Connections MCP / Identity Broker]
    B -.-> S[GitHub 等外部服务]
```

| 概念 | 在值班场景中怎么理解 |
| --- | --- |
| Harness | Hermes、OpenClaw 等负责理解目标、选择工具、组织回答。Custom 可接入自己的镜像，功能取决于镜像。 |
| Runtime 与隔离 | CetiRun 管理启动、路由、存储和生命周期。标准 Agent 默认在独立命名空间和 Kata 虚拟机中运行；绑定策略的 Team 还可限制模型、网络等。 |
| Skill、Memory、HOME | Skill 写“按什么步骤交接”，Memory 记“我偏好什么”，HOME 存“这次交接单”。保留文件不代表新会话自动读过它。 |
| 模型与身份 | AI Gateway 管理模型访问、用量和预算。能聊天不等于能读 GitHub，更不等于能改 Azure 资源。 |

同样的方法也能用于开发交接、知识查找和事件初筛：先限定可读数据，再要求给出依据，把变更操作留给人审批。

新增的运营练习优先采用只读检查：学员在 Portal 对照模型、用量和状态，再整理有证据的交接记录；有集群权限的管理员可另做 Agent Conditions、Pod 和 PVC 的只读诊断。实验 9 则由资源所有者为 Agent 授予实验资源组的 Reader，完成后撤销本次授权。备份恢复、升级、容量规划和 ADX 监控也适合作为后续独立实验，但需要专用环境、管理员权限或预置遥测数据，不在本次练习中改动共享平台。

**配套资料**：[本地演示文稿](./CetiRun-Agent-Runtime.pptx) 第 4–10 页讲架构和场景，第 14–20 页讲技能、记忆、隔离、身份、网关与运营。另见 [CetiRun 网站](https://azure.github.io/cetirun/)、[官方仓库](https://github.com/Azure/cetirun) 和 [v0.2.4 用户指南](https://github.com/Azure/cetirun/blob/v0.2.4/site/content/en/docs/user-guide/_index.md)。下文按安装脚本默认版本 `v0.2.4` 编写，按钮是否出现还取决于部署和 Team 策略。
