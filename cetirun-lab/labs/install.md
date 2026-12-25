# 实验 0｜管理员安装与交付

[返回课程](../README.md) · 已有 Portal？[直接登录](./first-agent.md)

在 **Linux / WSL 的 Bash** 中操作。先读[安装指南的前置要求](../setup/README.md)：准备好 Azure CLI、Git、Docker/buildx、kubelogin 等工具，以及订阅资源创建与角色分配、Entra 应用和组管理权限。准备一个已有的 Foundry / Azure OpenAI 模型部署，并确认能为它分配访问权限。仅有订阅 Owner 不代表有租户管理权限。

> 使用实验专用资源组。AKS 节点、磁盘、ADX、网络和模型调用可能计费，示例配置会关闭 ADX 自动停止。建议由讲师部署一套供多人使用，提前约定预算和回收时间。

## 1. 把安装工具放到正确的仓库

从本课程的 `cetirun-lab` 目录开始。脚本把自身上两级目录视为 CetiRun 源码根目录，并从那里创建发布版 worktree。因此要把本地 `setup` 复制到**新克隆的官方仓库**，不要在笔记仓库中直接运行安装脚本。以下步骤使用同一个 Bash 会话，首次执行前确认目标目录未被占用。

```bash
lab="$PWD"
src="$HOME/cetirun-src"
cfg="$HOME/.cetirun-v0.2.4/config.env"

git clone --branch v0.2.4 --single-branch \
  https://github.com/Azure/cetirun.git "$src" &&
  cd "$src" &&
  git describe --tags --exact-match HEAD &&
  cp -R "$lab/setup" ./setup
```

确认输出 `v0.2.4` 且 `setup/install.sh` 存在。此时源码目录多出未跟踪的 `setup` 是预期结果，不要提交；阶段 0 使用另一个干净的 worktree。

## 2. 登录 Azure，填写私有配置

```bash
az login
az account list --query '[].{Name:name,ID:id}' -o table
mkdir -p -m 700 "$(dirname "$cfg")"
cp -n setup/config.example.env "$cfg"
chmod 600 "$cfg"
```

用本机编辑器打开 `~/.cetirun-v0.2.4/config.env`。脚本会用 Bash `source` 读取它，只使用可信配置。保留 `RELEASE_TAG="v0.2.4"`，重点修改：

| 配置 | 怎么填 |
| --- | --- |
| `AZURE_SUBSCRIPTION`、`AZURE_LOCATION` | 上一步确认的订阅 ID、支持所需 AKS 版本和 VM 的区域 |
| `RESOURCE_GROUP`、`NODE_RESOURCE_GROUP`、`CLUSTER_NAME`、`DNS_PREFIX`、`PUBLIC_IP_DNS_LABEL` | 换成实验专用名称，公网 DNS 标签在区域内须唯一 |
| `FOUNDRY_SUBSCRIPTION`、`FOUNDRY_RESOURCE_GROUP`、`FOUNDRY_RESOURCE_NAME` | 已有模型资源所在订阅、资源组、账号名，不是项目显示名 |
| `MODEL_NAME`、`MODEL_DEPLOYMENT_NAME`、`MODEL_BASE_NAME`、`MODEL_API_VERSION` | 分别核对网关模型名、实际部署名、基础模型和支持的 API 版本，别照抄模板占位值 |
| `FOUNDRY_AUTH_MODE`、`MODEL_ROUTING_MODE`、`ENABLE_SHARED_SKILLS` | 本课使用 `entra-sp`、`direct`、`false` |
| `TLS_MODE` | 多人使用建议 `public-tls` 并填写 `ACME_EMAIL`；`selfsigned` 仅限测试，须通过可信渠道核验证书并配置客户端信任 |

## 3. 预检、部署、验收

```bash
bash setup/install.sh --config "$cfg" --dry-run --only-stage 0 &&
  bash setup/install.sh --config "$cfg" --dry-run --only-stage 1
```

预检不部署云资源，但可能准备本地工具和 worktree。若区域、配额、账号别名或版本检查失败，先修正再运行。确认费用和权限变更后执行：

```bash
bash setup/install.sh --config "$cfg"
```

逐阶段核对目标再确认。阶段 2 建 AKS 和 ADX，3 配入口、存储及身份，4 接模型，5 部署平台，6 验收。若阶段 3 中断，排除原因后可加 `--from-stage 3` 继续。仅复查已部署环境时执行：

```bash
bash setup/install.sh --config "$cfg" --only-stage 6
```

**交付标准**：阶段 6 通过，网关能调用模型，终端打印 `Portal URL`。未登录请求返回 `302` 或 `401` 是入口受保护的表现，不代表学员已获授权。

把学员加入 `cetirun-<CLUSTER_NAME>-users`，确保账号 `@` 前的别名唯一且仅含小写字母、数字和连字符。若租户要求管理员同意，按[安装指南](../setup/README.md)完成 Portal 应用授权。用一个学员账号验证能进入 **My Agents**，且可选 Hermes 和共享模型。只分发 Portal 地址和必要的证书信任说明，不分发私有目录或 CetiAdmin 密钥。

[下一步：创建值班助手 →](./first-agent.md)
