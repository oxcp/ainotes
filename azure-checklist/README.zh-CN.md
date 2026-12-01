# Azure Checklist 使用说明

> 🌐 语言 / Language: [English](README.md) | **中文**

网页版位于 `web`：自动发现原仓库中的 Azure 服务及架构专题，按服务和语言
下载 JSON，展示、筛选清单；支持将繁体中文内容本地转换为简体中文，
并在浏览器中按服务及 GUID 保留评审状态和备注，不依赖 Excel。
启动及使用说明见 [网页版说明](web/README.zh-CN.md)。

## 在线使用

直接在浏览器打开 [Azure Checklist 在线工具](https://oxcp.github.io/ainotes/azure-checklist/web/index.html)，
无需克隆仓库或安装 Node.js、Excel。

1. 选择要评审的 Azure 服务或架构专题及清单语言；默认服务为 AKS，语言跟随浏览器设置。
2. 浏览或筛选最佳实践检查项，逐项设置评审状态并填写备注。
3. 状态和备注仅保存在当前浏览器，不会上传至 GitHub，也不会跨浏览器或设备同步；清理站点数据会删除记录。在线站点与本地运行页面的记录互不共享。

在线版仍需能够访问 GitHub 数据源。目录 API 失败时，优先使用浏览器缓存，
没有有效缓存再使用站点附带的目录快照；具体检查条目仍从上游实时下载。
如需生成可本地使用的 Excel 文件，请使用下方的 PowerShell 方式。

## 网页本地使用

需要 Node.js 20 或更高版本；正常运行无需安装 npm 包或进行构建。
在本项目目录（`azure-checklist`，包含 `web` 子目录）打开 PowerShell，执行：

```powershell
node .\web\server.mjs
```

保持终端运行，在浏览器打开 **http://127.0.0.1:4173**。

如果端口被占用，在同一 PowerShell 窗口执行：

```powershell
$env:PORT = "4174"
node .\web\server.mjs
```

然后访问 **http://127.0.0.1:4174**。

默认服务为 **AKS**；每次打开或刷新页面，语言按浏览器语言偏好选择，没有支持的语言时回退到英语；可以通过下拉列表切换服务和语言。

> [!tip]
> 页面通过GitHub API获取数据源中最新支持的服务目录和语言列表。下载目录清单需要能够访问 `api.github.com` 和 `raw.githubusercontent.com`。
> - GitHub 的公开 API 有限流：未认证请求通常每个出口 IP 每小时 60 次
> - 点击“从 GitHub 重新载入”可重试实时目录，浏览器不需要 GitHub Token。
> 目录 API 成功返回后，验证并立即使用其结果，同时写入当前浏览器的 `localStorage`，替换上次成功的暂存内容。
>
> API 失败（包括 HTTP 错误、限流、网络错误、超时或无效数据）时，优先使用浏览器缓存，没有有效缓存再使用随站点发布的 `web/catalog-snapshot.json`。
> - 页面会明确提API失败，无法获取最新的服务和语言列表。当前将使用浏览器缓存，或使用随站点发布的 `web/catalog-snapshot.json`。
>
> **具体的检查条目内容仍从上游实时下载。**，不依赖于GitHub API调用。

> [!note]
> - 状态与备注只保存在当前浏览器，**不会上传至 GitHub。**
> - 使用完毕后，在终端按 `Ctrl+C` 停止服务器。

<details>
<summary>针对网站维护者说明</summary>

维护者可使用 Node.js 和已登录的 GitHub CLI（`gh`），在本项目目录重新生成目录快照：

```powershell
node .\web\scripts\update-catalog.mjs
```

将更新后的 `web/catalog-snapshot.json` 随网站一起提交和部署。

</details>


## PowerShell 本地使用

`Import-Checklist.ps1` 将本地 JSON 清单导入 Excel 模板，另存为新的 `.xlsm` 文件。

需要 **Windows + 已安装桌面版 Excel + PowerShell 7**，无需安装 Python、
npm 或其他包，不需要允许 VBA 宏，也不需要启用“信任对 VBA 项目对象模型的访问”。

在 `Import-Checklist.ps1` 所在目录（本项目的 `azure-checklist` 目录）
打开终端，先下载 AKS 清单，例如繁体中文版：

```powershell
Invoke-WebRequest `
  -Uri "https://raw.githubusercontent.com/Azure/review-checklists/main/checklists/aks_checklist.zh-Hant.json" `
  -OutFile .\aks_checklist.zh-Hant.json
```

默认模板 `review_checklist.xlsm` 已放在与 `Import-Checklist.ps1` 相同的目录。
在该目录执行导入，无需指定模板路径：

```powershell
pwsh -NoProfile -File .\Import-Checklist.ps1 `
  -JsonPath .\aks_checklist.zh-Hant.json `
  -OutputPath .\review_checklist_aks_imported.xlsm
```

| 参数 | 含义 |
|---|---|
| `JsonPath` | 需要导入的本地 JSON 文件 |
| `TemplatePath` | 可选，指定已有 `.xlsm` 模板；默认读取 `Import-Checklist.ps1` 所在目录下的 `review_checklist.xlsm` |
| `OutputPath` | 新生成的 `.xlsm` 文件路径，文件不能已存在，原模板不会修改 |

下载其他语言时，将 URL 和 JSON 文件名中的 `zh-Hant` 改为 `en`、`ja`、
`ko`、`es` 或 `pt`。上游没有简体中文文件。

若省略 `TemplatePath`，脚本从 **`Import-Checklist.ps1` 所在目录** 查找
`review_checklist.xlsm`，不受 PowerShell 当前工作目录影响。
也可以用 `-TemplatePath` 指定其他模板的绝对路径或相对于当前工作目录的路径。
如需保留某份已经填写的评审记录，必须把那份文件作为模板：

```powershell
pwsh -NoProfile -File .\Import-Checklist.ps1 `
  -JsonPath .\new-checklist.json `
  -TemplatePath .\my-reviewed-checklist.xlsm `
  -OutputPath .\my-reviewed-checklist-updated.xlsm
```

如果提示脚本执行被禁止，在 `pwsh` 后加上 `-ExecutionPolicy Bypass`，
仅对本次 PowerShell 进程生效，无需修改全局执行策略。
若电脑受企业策略管理，此参数不一定能覆盖组织限制。

输出目录须已存在，输出文件须不存在，且扩展名须为 `.xlsm`；
程序拒绝覆盖模板或任何已有文件。它创建独立、不可见的 Excel 实例，
禁用宏和事件，禁止更新外部工作簿链接，以只读方式打开模板，
另存新文件，并关闭自己创建的实例，不操作用户已经打开的 Excel。
打开、切换计算模式、保存及关闭时，如果 Excel 暂时忙碌并拒绝 COM 调用，
程序最多重试 30 秒；其他错误立即报错。
Excel 本身可能受本机加载项、受保护视图或企业策略影响。

## Excel/VBA 分析文档

原工作簿的按钮调用链、JSON 到单元格的映射、VBA 摘录说明及独立程序与原宏的差异，
已移至 [原始excel执行宏说明](excel_vba.md)，仅保留中文版。
