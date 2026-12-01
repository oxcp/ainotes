# Azure 多服务、多语言清单网页

把 VBA / PowerShell 导入程序的「JSON → 标准化条目 → 按 GUID 恢复评审记录」
流程改成浏览器页面，不调用 Excel，不修改任何 XLSM，也不依赖后端数据库。
界面及表格随选择的服务、语言一起更新；简体中文由对应繁体中文内容在浏览器本地转换。

## 启动

需要 Node.js 20 或更高版本。**正常运行不需要安装 npm 包或进行构建。**
在本项目目录（`azure-checklist`，包含 `web` 子目录）执行：

```powershell
node .\web\server.mjs
```

浏览器打开 **http://127.0.0.1:4173**。服务仅监听本机。
不要直接双击 HTML 文件，ES 模块应通过 HTTP 加载。
如果端口被占用，可在同一 PowerShell 窗口指定其他端口：

```powershell
$env:PORT = "4174"
node .\web\server.mjs
```

## 数据来源和页面行为

每次打开页面及点击重新载入按钮，先从 GitHub API 获取实时目录：

```text
https://api.github.com/repos/Azure/review-checklists/git/trees/main:checklists
```

页面按 `<服务前缀>_checklist.<语言>.json` 自动识别服务和实际可用语言，
忽略模板、schema、master 汇总文件。服务下拉列表同时包含 Azure 服务、
工作负载及架构专题；不是写死的服务白名单，新前缀会自动出现。
已有服务显示易读名称，新前缀默认显示文件前缀，保留 `postgreSQL` 等大小写。
切换服务或语言后，浏览器下载：

```text
https://raw.githubusercontent.com/Azure/review-checklists/main/checklists/<服务前缀>_checklist.<语言>.json
```

支持原仓库现有的 `en`、`zh-Hant`、`ja`、`ko`、`es`、`pt`，
另增加简体中文展示选项 `zh-Hans`。缺少文件的语言会标记“未提供”并禁用。
切换服务时，如果当前语言不可用，优先使用英语，否则使用该服务第一个支持的
语言，并明确提示，不会静默显示另一服务的内容。
每次打开或刷新页面，默认服务为 AKS；按浏览器语言偏好顺序选择第一个支持的语言，
区分简体和繁体中文，没有支持的语言时回退到英语。仍可通过下拉列表手动切换。
若上游删除 AKS，则选择目录中的第一个可用服务。
下载需要能够访问 `api.github.com` 和 `raw.githubusercontent.com`；
GitHub API 未认证请求可能限流（HTTP 403 / 429），页面会提示并提供重试。
HTML 的 GitHub `tree` 地址不能当 JSON 下载地址。

### 简体中文如何生成

选择“简体中文”时，仍下载该服务的 `*.zh-Hant.json`，由本地 OpenCC
将标题、分类、子分类、建议、描述、WAF、服务、严重性、状态及其说明、
JSON 自带备注等展示文字转成简体；下拉筛选项也使用转换后的文本。
这只是繁简转换，不是重新翻译或修正上游内容。
URL、ID、GUID、来源路径、Graph 查询及用户填写的备注保持原样。
如果服务没有繁体版本，简体选项也不可用，不会拿英文冒充简体或请求
不存在的 `*.zh-Hans.json` / `*.zh-CN.json`。

- 展示 ID、设计领域、子领域、检查建议、描述、WAF、服务、严重性、状态及备注。
  文档与培训链接可以直接打开；展开技术详情可查看 GUID、来源、AMMP、
  WAF 权重和 Graph 查询。Graph 查询只展示，不执行。
- 标题、发布状态和更新日期取自 `metadata`。状态及严重性标签取自当前语言
  的 JSON，支持普通数组以及连续编号对象 `{"0": {...}, "1": {...}}`。
- 可按关键字、设计领域、WAF、严重性和状态组合筛选，显示评审进度及数量。
  数据完整加载后才替换旧表格；失败时显示错误并保留旧数据，可以重试。
  快速切换服务或语言时取消旧请求，避免较慢的旧响应覆盖新选择。
- 状态及备注按“服务前缀 + 小写 GUID”写入当前浏览器的 `localStorage`，切换语言或刷新
  页面后仍可恢复；相同 GUID 的状态使用上游状态列表的固定顺序索引转换为
  当前语言标签。不同服务即使包含相同 GUID 也不会互相覆盖；
  原 AKS 网页保存的 GUID 记录会作为 AKS 记录兼容读取。
  无 GUID 的条目仅在当前加载期间保留编辑。
  不同浏览器、域名或端口不共享记录；清理站点数据会删除记录。没有云端同步，
  不会把备注发送给 GitHub。浏览器储存并非加密保险箱，请勿填写敏感信息。
- 若浏览器存储被禁用、已满或已有数据损坏，页面明确提示仅在内存中保留。
  重新下载同语言时，已有 GUID 的本地评审记录优先于下载内容。
- 上游翻译可能滞后，页面不补齐不同语言之间缺少的项目。
  简体与繁体使用相同源文件、相同项目数量；其余数量与内容以实际下载结果为准。

## 代码结构与验证

`model.mjs` 对应原 `get_object_property`、`update_row` 的数据映射与 GUID
恢复规则；`app.mjs` 负责下载、取消、渲染、筛选和本地保存；
`catalog.mjs` 解析服务目录；`i18n.mjs` 为界面翻译；
`server.mjs` 是只提供页面文件的本地静态服务。
所有 JSON 文本作为文本节点展示，外链仅允许 HTTP(S)。

`vendor` 包含 OpenCC 转换模块和原始许可证，**需要提交和部署整个目录**。
它让正常运行仍无需安装 npm 包，也不依赖外部 CDN，可直接部署到 GitHub Pages。
升级 `opencc-js` 后，在 `web` 目录执行 `npm.cmd run vendor` 重新生成并提交
模块及许可证。转换完全在本机执行，不向翻译服务发送清单或备注。

仅开发测试需要安装依赖。在本目录执行：

```powershell
npm.cmd ci
npm.cmd test
npm.cmd run test:browser
```

浏览器测试默认使用本机 Microsoft Edge，自动启动并关闭测试服务器；
测试端口 4173 需空闲；可设置 `$env:PORT = "4175"` 使用其他端口。
可在 `playwright.config.mjs` 中调整浏览器 channel。
测试包含真实 GitHub 下载，因此需要网络，且不会固定假设上游条目数量。
