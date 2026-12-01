# JSON 导入 Checklist 的实际逻辑

[English](README.md) | 简体中文

网页版位于 `web`：自动发现原仓库中的 Azure 服务及架构专题，按服务和语言
下载 JSON，展示、筛选清单；支持将繁体中文内容本地转换为简体中文，
并在浏览器中按服务及 GUID 保留评审状态和备注，不依赖 Excel。
启动及使用说明见 [网页版说明](web/README.zh-CN.md)。

分析对象是 `..\review_checklist.xlsm` 内嵌的 VBA，而不是同目录的
`Sheet1.vb`：两者不是同一版本。工作簿当前显示版本为 **v1.5.4**，
其表头为 A:U 共 21 列；旁边旧源码只有 18 列，直接照搬会错列。

## 1. 按钮如何执行

工作簿 ZIP 内的 `xl/drawings/vmlDrawing1.vml` 将
“Import checklist from JSON”绑定到 `[0]!Sheet1.import_checklist`。
完整调用链如下：

```text
import_checklist
  └─ import_checklist_fromfile(json_file, "")
       ├─ get_user_input                 暂存原评审记录
       ├─ ShowColumns("all")             本地文件模式，metadata_col_offset = 0
       ├─ ADODB.Stream                   按 UTF-8 读取 JSON
       ├─ JsonConverter.ParseJson        转成 Dictionary / Collection
       └─ import_checklist_fromvariable(json_object, source, 10, ...)
            ├─ ClearColumnFilters
            ├─ DisableStuff              暂停计算、屏幕刷新
            ├─ 更新 metadata、status、yesno
            ├─ 遍历 items
            │    └─ update_row
            │         ├─ get_object_property
            │         ├─ get_user_input_from_guid
            │         ├─ Range(...).Value = newrow
            │         └─ Hyperlinks.Add
            ├─ 清理旧明细尾行
            ├─ 更新 categories、waf、severities
            └─ EnableStuff               恢复自动计算、屏幕刷新
```

这条本地导入路径不下载文件、不发送遥测，也不执行导入的 Graph 查询；
它只把查询文本写进单元格。原按钮不主动保存工作簿，保存由用户完成。
`ShowColumns("all")` 实际只取消隐藏 A:E，并继续隐藏 K（AMMP），
不是把所有列都显示出来。

## 2. JSON 怎样填入单元格

`items` 的原始顺序就是 Excel 行顺序，第一条写入第 **10** 行，不排序，
也不是用 ID 查找并覆盖原行。每条组装一个 21 元素 `newrow`，
一次性写入该行 A:U，再单独给 L、M 创建超链接。

| Checklist 列 | JSON 字段 / 规则 |
|---|---|
| A / ID | `id` |
| B / Design Area | `category` |
| C / Sub Area | `subcategory` |
| D / WAF Pillar | `waf` |
| E / Service | `service` |
| F / Checklist item | `text` |
| G / Description | `description` |
| H / Severity | `severity` |
| I / Status | 优先恢复同 GUID 旧状态，否则 `status` 或 `status.name`，最后取默认状态 |
| J / Comment | 优先恢复同 GUID 旧备注，否则 `comments` |
| K / AMMP | 设计意图为布尔 `ammp` 转成本地化 Yes/No，原实现有下述缺陷 |
| L / More info | `link`，显示文字 `More info` |
| M / Training | `training`，显示文字 `Training` |
| N / Graph Query | `graph`，空时回退 `graph_success` |
| O / GUID | `guid` |
| P:T | `security`、`cost`、`scale`、`simple`、`ha`，数值权重 |
| U / Source File | 读取 `checklist`；缺失时设计意图为本地 JSON 路径，原实现有下述缺陷 |

链接为空或长度达到 256 字符时，原宏不创建超链接，单独程序保持这一限制。
缺失的文本字段置空；以 `nbsp` 结尾的字符串也被视为空白。
导入不会自动生成缺失的 ID / GUID，也不会根据明细自动生成分类列表。

| JSON 区块 | 写入位置 |
|---|---|
| `metadata.name` | `Checklist!A6` |
| `metadata.state` | `Checklist!A7` |
| `metadata.waf` | `Checklist!C7` |
| `metadata.timestamp` | `Checklist!B8` |
| `status[].name` / `.description` | `Values!B2:B...` / `J2:J...` |
| `yesno[].name` | `Values!M2:M...`，前两项作为 Yes、No |
| `categories[].name` | `Values!C2:C...` |
| `waf[].name` | `Values!L2:L...` |
| `severities[].name` | `Values!A2:A...` |

Values 是隐藏的辅助表，供已有下拉验证、公式及仪表盘使用；导入函数本身
不重建仪表盘或数据验证规则。缺失的可选列表保留模板原值。
默认状态取 JSON `status` 第一项的名称，未提供时为 `Not verified`。
各列表以及 `items` 都支持普通数组，也支持翻译文件中的连续编号对象
`{"0": {...}, "1": {...}}`。

### 已有状态和备注如何保留

原宏先扫描旧表：从第 10 行开始，到 B 列遇空或行号达到 2000 为止。
只有备注非空，或状态不同于旧 `Values!B2` 的记录，才保存
`GUID -> (Status, Comment)`。导入新条目时用 GUID 忽略大小写匹配，
命中后旧状态与旧备注成对覆盖 JSON 的评审记录。因此改变排序不影响匹配，
改变 GUID 则不能恢复原记录；重复 GUID 使用第一个已保存记录。

## 3. 原始代码与独立程序

- `original_vba\ChecklistImport.bas`：从该 XLSM **实际提取**的相关常量、
  全局变量及本地导入调用链（保留原始逻辑和缺陷）。
- `original_vba\JsonConverter.bas`：从该 XLSM 实际提取的 JSON 解析模块。
- `Import-Checklist.ps1`：将上述流程改写为可从命令行运行的程序。

VBA 摘录是溯源参考，不是可双击运行的程序：原代码的未限定
`Cells` / `Range`、`ThisWorkbook`、`Selection` 依赖 Excel 宿主和活动表；
它还依赖 Microsoft Scripting Runtime。无需把这些 VBA 导回工作簿，
运行下面的 PowerShell 程序即可。

### 运行

需要 **Windows + 已安装桌面版 Excel + PowerShell 7**，无需安装 Python、
npm 或其他包，不需要允许 VBA 宏，也不需要启用“信任对 VBA 项目对象模型的访问”。

在 `Import-Checklist.ps1` 所在目录（本项目的 `azure-checklist` 目录）
打开终端，先下载 AKS 清单，例如繁体中文版：

```powershell
Invoke-WebRequest `
  -Uri "https://raw.githubusercontent.com/Azure/review-checklists/main/checklists/aks_checklist.zh-Hant.json" `
  -OutFile .\aks_checklist.zh-Hant.json
```

然后执行导入。以下模板路径仅为示例，请替换为本机实际的 `.xlsm` 路径：

```powershell
pwsh -NoProfile -File .\Import-Checklist.ps1 `
  -JsonPath .\aks_checklist.zh-Hant.json `
  -TemplatePath "D:\HandsOn\review-checklists\spreadsheet\review_checklist.xlsm" `
  -OutputPath .\review_checklist_aks_imported.xlsm
```

| 参数 | 含义 |
|---|---|
| `JsonPath` | 需要导入的本地 JSON 文件 |
| `TemplatePath` | 已存在的 Excel `.xlsm` 模板，替换为实际路径 |
| `OutputPath` | 新生成的 `.xlsm` 文件路径，文件不能已存在，原模板不会修改 |

下载其他语言时，将 URL 和 JSON 文件名中的 `zh-Hant` 改为 `en`、`ja`、
`ko`、`es` 或 `pt`。上游没有简体中文文件。

若省略 `TemplatePath`，脚本默认查找其所在目录的上一级中的
`review_checklist.xlsm`；本项目没有附带模板，因此建议显式指定。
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

### 与原宏的明确差异

1. **修复来源字段不一致。** 原数组分支补充 `source`，但 `update_row`
   读取 `checklist`，导致 U 列常为空；独立版统一读取 `checklist`，
   缺失时写实际 JSON 完整路径。
2. **修复数值和布尔值被忽略。** 原 `get_object_property` 仅保留字符串
   或嵌套对象字段，JSON 数字和布尔值返回空字符串。结果是数字类型的
   P:T 权重丢失，布尔 AMMP 也不能通过后面的 `vbBoolean` 判断。
   独立版直接读取布尔值，支持 JSON 数字和数值字符串权重。
3. **完整清理残留。** 原清理遇第一个空记录就停止，且没有清理 P:U；
   部分 Values 清理还误用活动表判空。独立版清理整个旧明细使用区域
   A:U 和旧超链接，并清理已提供列表的旧值及状态说明，不删除格式。
4. **更稳妥地保留评审记录。** 扫描整个旧明细使用区域，不受 2000 行
   或中间空行限制；空 GUID 不参与恢复，避免无标识条目之间误匹配。
5. **显式报错而非部分成功。** 预先验证 JSON 结构、连续编号及模板列头；
   出错不发布输出文件。不实现多清单合并、WAF 筛选和在线下载等其他按钮。
   本工具限定最多 4990 条（第 10–4999 行），避免越过原导入函数的
   5000 行清理边界；原宏这个边界实际上未限制写入循环。
6. **文本按文本写入。** 保留 ID 前导零，并防止以 `=` 开头的 JSON 文本
   被当作 Excel 公式执行。P:T 权重仍按数字写入。使用 Excel 自己另存，
   而非通过 openpyxl 重写，以保留宏、窗体按钮、图表等工作簿对象。
