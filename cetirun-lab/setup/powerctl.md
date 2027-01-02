<!-- Copyright (c) Microsoft Corporation. Licensed under the MIT License. -->

# CetiRun AKS & ADX 启停控制脚本（`powerctl.sh`）

[powerctl.sh](./powerctl.sh) 用于在 Linux / WSL 环境下统一查询、启动或停止 CetiRun 所使用的 **Azure Data Explorer (ADX / Kusto)** 集群与 **Azure Kubernetes Service (AKS)** 集群，并在每次执行时提供状态预检、定时轮询、超时/重试控制以及起止时间戳与耗时统计。

---

## 前置要求

- 已安装 `az`（Azure CLI）并完成 `az login`，当前登录账号对目标资源组内的 AKS 和 ADX 具备读取与启停权限。
- 已安装 `kubectl` 和 `jq`（用于通过私有 kubeconfig 自动备份/移除/恢复 `cetirun-cetiadmin-admission` Webhook；如显式传入 `--skip-webhook` 则不依赖 `kubectl`）。
- 可选：`python3`（+ `PyYAML`），用于在首次运行时从 `~/.cetirun-*` 私有安装目录的 `environment.yaml` 自动提取资源名称与私有 kubeconfig 路径。
- 脚本中所有 Azure CLI / ARM REST 调用均显式指定 `--subscription` 或订阅路径，所有 `kubectl` 调用均显式指定私有 `KUBECONFIG`，**不会修改全局默认 `az` 订阅或 `~/.kube/config`**。

---

## 工作方式

### 1. 自动参数发现与配置缓存（`setup/power.conf`）

脚本运行需要以下非敏感定位参数：`SUBSCRIPTION_ID`、`RESOURCE_GROUP`、`AKS_CLUSTER_NAME`、`ADX_CLUSTER_NAME`（及用于显示的 `SUBSCRIPTION_NAME`），以及在未指定 `--skip-webhook` 时用于管理 CetiAdmin Webhook 的 `KUBECONFIG_PATH` 与 `WEBHOOK_BACKUP_FILE`。获取顺序如下：

1. **优先读取配置文件**：默认读取 `setup/power.conf`（可通过 `--config <path>` 指定其他路径）。
2. **自动发现缺失参数**（首次运行、缺少字段或传入 `--discover` 时触发）：
   - 扫描本机最近使用的 `~/.cetirun-*` 目录，从 `config.env`、`stage2-outputs.json`、`stage3-outputs.json`、`environment.yaml` 中提取非敏感的资源定位字段与私有 `kubeconfig` 路径（不读取任何密钥或凭据文件）。
   - `WEBHOOK_BACKUP_FILE` 默认与私有 `kubeconfig` 保存在同一仓库外目录（例如 `~/.cetirun-<tag>/cetirun-cetiadmin-admission.backup.json`，权限 `600`）。
   - 调用 Azure CLI 只读接口解析订阅 ID/名称，并在已知资源组内查询唯一的 AKS 与 ADX（`Microsoft.Kusto/clusters`）集群名称。
3. **交互补齐**：如果仍有无法自动获取的参数，在交互终端提示用户输入；若处于非交互终端则明确报错并提示缺失字段名。
4. **自动保存复用**：首次生成或参数发生补全/变更时，脚本会将结果写回 `setup/power.conf`（仅含非敏感定位信息，尝试设置 `600` 权限），后续运行直接读取配置文件。

> **注意**：`setup/power.conf` 包含环境对应的订阅 ID 与资源名称，请勿提交到公开仓库。

### 2. CetiAdmin Webhook 自动备份移除与开机恢复

AKS 控制面的停机前置检查会静态拦截对 `rbac.authorization.k8s.io/clusterroles` 配置了 `CREATE/UPDATE` 且 `failurePolicy: Fail` 的 `ValidatingWebhookConfiguration`，因此直接运行 `az aks stop` 会被 CetiRun 的 `cetirun-cetiadmin-admission` 阻止（`BadRequest`）。

脚本默认（除非传入 `--skip-webhook`）自动安全处理该冲突，且**仅操作 `ValidatingWebhookConfiguration/cetirun-cetiadmin-admission`**（不触碰 `MutatingWebhookConfiguration` 或其他 Webhook），操作前会核对私有 `kubeconfig` 指向的集群与 `AKS_CLUSTER_NAME` 一致：

- **`stop`（停机前）**：
  1. 导出 `ValidatingWebhookConfiguration/cetirun-cetiadmin-admission` JSON，清理集群生成的元数据字段（`uid`、`resourceVersion`、`generation`、`creationTimestamp`、`managedFields`），保留原有 Helm 注解与标签；
  2. 写入 `WEBHOOK_BACKUP_FILE`（权限 `600`）并校验 `metadata.name` 正确后，才执行 `kubectl delete` 临时移除；
  3. 再发送 `az aks stop --no-wait`。若后续停机请求异常失败，脚本会打印备份路径和恢复命令。
- **`start`（开机后）**：
  1. 等待 AKS 进入 `Running/Succeeded` 且 Kubernetes API Server `/readyz` 可达；
  2. 若检测到 `cetirun-cetiadmin-admission` 缺失，先等待 `cetirun-system/cetirun-sandbox-admission` 至少有 1 个副本就绪（上限 `180s`），再执行 `kubectl create -f <WEBHOOK_BACKUP_FILE>` 干净恢复（不注入多余的 `last-applied-configuration`），并校验已存在；
  3. 即使 AKS 本身已处于 `Running/Succeeded`（跳过 `az aks start`），`start` 也会检查并在缺失时自动补恢复 Webhook。
- **`status`（只读查询）**：
  - 当 AKS 处于 `Running` 时，顺便只读检查 `cetirun-cetiadmin-admission` 在集群中的存在状态以及本地是否存在备份文件。

> **安全机制说明**：若停机恢复期间 Webhook 尚未重建，CetiRun Operator 会自动以 fail-closed 方式暂停 CetiAdmin；待 Webhook 恢复且 `cetirun-sandbox-admission` 就绪后，Operator 会自动重新拉起 CetiAdmin。若本地备份文件意外丢失，重跑 `make deploy` 也可由 Helm 重建。

### 3. 状态预检与跳过逻辑

执行 `start` 或 `stop` 前，脚本会先查询目标服务的实时状态：

- **ADX**：通过 ARM REST API `2024-04-13` 查询 `properties.state` 与 `properties.provisioningState`（无需单独安装 `az kusto` 扩展）。
- **AKS**：通过 `az aks show` 查询 `powerState.code` 与 `provisioningState`。

判断规则如下：

- **已处于目标状态**（`start` 时为 `Running/Succeeded`，`stop` 时为 `Stopped/Succeeded`）：打印提示信息并直接跳过，结果记为 `SKIPPED`。
- **已处于对应过渡态**（`Starting` 或 `Stopping`）：不重复发送启动/停止请求，直接进入定时轮询等待完成。
- **需要变更状态**：
  - ADX 发送 `POST .../start` 或 `POST .../stop`；
  - AKS 发送 `az aks start --no-wait` 或 `az aks stop --no-wait`。

### 4. 默认执行顺序

当 `--target all`（默认）时：

- **`start`（启动）**：先启动 **ADX**，再启动 **AKS**。这样可以确保 AKS 中的 `cetirun-adx-mon-ingestor` 在集群恢复后能够立即解析 ADX 域名。
- **`stop`（停止）**：先停止 **AKS**，再停止 **ADX**。

### 5. 定时轮询与双重上限

触发启动/停止后，脚本按 `--poll-interval`（默认 `15` 秒）定时查询状态并打印进度，直到满足以下任一条件结束：

- 目标服务进入目标状态且 `provisioningState=Succeeded` → 结果记为 **`SUCCESS`**；
- `provisioningState=Failed` → 结果记为 **`FAILED`**；
- 达到 `--max-retries`（默认 `40` 次）或单服务耗时达到 `--timeout`（默认 `900` 秒）→ 结果记为 **`TIMEOUT`**。

### 6. 时间戳与执行汇总

每次运行都会在头部打印开始时间与完整运行参数，在末尾打印结束时间、总耗时以及 ADX/AKS 各自的结果、初始状态 → 最终状态和单服务耗时。所有目标服务均为 `OK` / `SUCCESS` / `SKIPPED` 时返回退出码 `0`，任一服务 `FAILED` / `TIMEOUT` 时返回非 `0`。

---

## 命令用法

```bash
bash setup/powerctl.sh <start|stop|status> [选项]
```

### 动作（必填）

| 动作 | 说明 |
| --- | --- |
| `status` | 仅查询并输出当前 ADX / AKS 状态（只读，不做启停） |
| `start` | 启动目标服务（`--target all` 时先 ADX 后 AKS） |
| `stop` | 停止目标服务（`--target all` 时先 AKS 后 ADX） |

### 选项

| 选项 | 默认值 | 说明 |
| --- | --- | --- |
| `--target <all\|aks\|adx>` | `all` | 指定操作范围：全部、仅 AKS 或仅 ADX |
| `--config <path>` | `setup/power.conf` | 指定配置文件路径 |
| `--poll-interval <秒>` | `15` | 状态轮询间隔（正整数，秒） |
| `--max-retries <次>` | `40` | 单服务最大轮询次数（正整数） |
| `--timeout <秒>` | `900` | 单服务等待超时上限（正整数，秒） |
| `--skip-webhook` | 关闭 | 跳过 `cetirun-cetiadmin-admission` Webhook 的自动备份、移除与恢复 |
| `--discover` | 关闭 | 忽略配置文件中的已有资源字段，重新自动发现并覆盖保存 |
| `-h`, `--help` | - | 显示帮助信息 |

---

## 常用示例

```bash
# 1. 只读查询当前 ADX 和 AKS 状态（首次运行会自动发现并生成 setup/power.conf）
bash setup/powerctl.sh status

# 2. 启动 ADX 和 AKS（先启 ADX，再启 AKS）
bash setup/powerctl.sh start

# 3. 停止 AKS 和 ADX（先停 AKS，再停 ADX）
bash setup/powerctl.sh stop

# 4. 仅启动 ADX 或仅停止 AKS
bash setup/powerctl.sh start --target adx
bash setup/powerctl.sh stop --target aks

# 5. 自定义轮询间隔、最大重试次数与超时上限（例如间隔 20s，最多 45 次，超时 1200s）
bash setup/powerctl.sh start --poll-interval 20 --max-retries 45 --timeout 1200

# 6. 切换或重建集群后，强制重新自动发现并覆盖 setup/power.conf
bash setup/powerctl.sh status --discover

# 7. 使用自定义配置文件管理多套环境
bash setup/powerctl.sh status --config ~/.cetirun-dev/power.conf
```

---

## 配置文件示例（`setup/power.conf`）

以下为合成占位示例，首次执行脚本后会自动生成：

```bash
SUBSCRIPTION_ID="00000000-0000-0000-0000-000000000000"
SUBSCRIPTION_NAME="example-subscription"
RESOURCE_GROUP="rg-cetirun-example"
AKS_CLUSTER_NAME="aks-cetirun-example"
ADX_CLUSTER_NAME="adxexample01"
KUBECONFIG_PATH="/home/user/.cetirun-v0.2.4/kubeconfig"
WEBHOOK_BACKUP_FILE="/home/user/.cetirun-v0.2.4/cetirun-cetiadmin-admission.backup.json"
```

---

## 输出示例

```text
============================================================
CetiRun AKS & ADX 启停控制
============================================================
开始时间:     2026-12-31 22:39:00 CST
执行动作:     status
目标范围:     all
配置文件:     /path/to/cetirun/setup/power.conf
订阅:         example-subscription (00000000-0000-0000-0000-000000000000)
资源组:       rg-cetirun-example
AKS 集群:     aks-cetirun-example
ADX 集群:     adxexample01
Kubeconfig:   /home/user/.cetirun-v0.2.4/kubeconfig
Webhook 备份: /home/user/.cetirun-v0.2.4/cetirun-cetiadmin-admission.backup.json
轮询策略:     间隔 15s / 最大重试 40 次 / 超时上限 900s
============================================================
...
============================================================
执行汇总 (status)
------------------------------------------------------------
开始时间:     2026-12-31 22:39:00 CST
结束时间:     2026-12-31 22:39:04 CST
总计耗时:     4s
ADX (adxexample01): 结果=OK | 状态: Stopped/Succeeded -> Stopped/Succeeded | 耗时: 1s
AKS (aks-cetirun-example): 结果=OK | 状态: Running/Succeeded -> Running/Succeeded | 耗时: 3s
Webhook (cetirun-cetiadmin-admission): PRESENT (无本地备份)
============================================================
```
