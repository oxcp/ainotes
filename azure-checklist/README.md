# Azure Checklist Usage Guide

English | [简体中文](README.zh-CN.md)

The web version is in `web`. It automatically discovers Azure services and
architecture topics in the upstream repository, downloads JSON by service and
language, and displays and filters checklists. It supports local conversion from
Traditional to Simplified Chinese and stores review statuses and comments in the
browser by service and GUID, without depending on Excel.
For startup and usage instructions, see the [web guide (Chinese)](web/README.zh-CN.md).

## Running the Web Version Locally

Requires Node.js 20 or later. No npm package installation or build is needed for
normal use. Open PowerShell in this project directory (`azure-checklist`,
containing the `web` subdirectory) and run:

```powershell
node .\web\server.mjs
```

Keep the terminal running and open **http://127.0.0.1:4173** in your browser.
The default service is **AKS**. On each page load or refresh, the language follows
the browser's language preferences, distinguishing Simplified and Traditional
Chinese and falling back to English if none is supported. Use the dropdowns to
change the service or language. Downloading the catalog and checklists requires access
to `api.github.com` and `raw.githubusercontent.com`.
Statuses and comments stay in the current browser and are not uploaded to GitHub.
Press `Ctrl+C` in the terminal to stop the server when finished.

If the port is occupied, run the following in the same PowerShell window:

```powershell
$env:PORT = "4174"
node .\web\server.mjs
```

Then open **http://127.0.0.1:4174**.

This is a static website with dynamic browser-side interaction: JSON downloads,
table rendering, filtering, and language conversion all happen in the browser.
`server.mjs` only serves static files; it does not process checklist business logic.
You can also use another static HTTP server or GitHub Pages without a Node.js
backend; serve `.mjs` files with a JavaScript MIME type.
Do not open the HTML file by double-clicking it; ES modules should load over HTTP.

## Running PowerShell Locally

`Import-Checklist.ps1` imports a local JSON checklist into an Excel template and
saves a new `.xlsm` file.

Requires **Windows + desktop Excel installed + PowerShell 7**. No Python, npm,
or other packages are needed. You do not need to enable VBA macros or
"Trust access to the VBA project object model".

Open a terminal in the directory containing `Import-Checklist.ps1`
(`azure-checklist` in this project). First download an AKS checklist, for example
the Traditional Chinese version:

```powershell
Invoke-WebRequest `
  -Uri "https://raw.githubusercontent.com/Azure/review-checklists/main/checklists/aks_checklist.zh-Hant.json" `
  -OutFile .\aks_checklist.zh-Hant.json
```

The default template, `review_checklist.xlsm`, is included alongside
`Import-Checklist.ps1`. Run the import from that directory without specifying
a template path:

```powershell
pwsh -NoProfile -File .\Import-Checklist.ps1 `
  -JsonPath .\aks_checklist.zh-Hant.json `
  -OutputPath .\review_checklist_aks_imported.xlsm
```

| Parameter | Meaning |
|---|---|
| `JsonPath` | Local JSON file to import |
| `TemplatePath` | Optional existing `.xlsm` template; defaults to `review_checklist.xlsm` in the directory containing `Import-Checklist.ps1` |
| `OutputPath` | Path for the new `.xlsm` file; it must not already exist, and the original template is not modified |

To download another language, replace `zh-Hant` in both the URL and JSON filename
with `en`, `ja`, `ko`, `es`, or `pt`. The upstream repository has no Simplified
Chinese file.

If `TemplatePath` is omitted, the script looks for `review_checklist.xlsm` in the
**directory containing `Import-Checklist.ps1`**, regardless of the current
PowerShell working directory. You can also use `-TemplatePath` to select another
template with an absolute path or a path relative to the current working
directory. To preserve an existing review,
you must use that reviewed workbook as the template:

```powershell
pwsh -NoProfile -File .\Import-Checklist.ps1 `
  -JsonPath .\new-checklist.json `
  -TemplatePath .\my-reviewed-checklist.xlsm `
  -OutputPath .\my-reviewed-checklist-updated.xlsm
```

If script execution is blocked, add `-ExecutionPolicy Bypass` after `pwsh`.
This applies only to the current PowerShell process and does not change the
global execution policy. On an organization-managed computer, this option may
not override organizational restrictions.

The output directory must already exist, the output file must not exist, and
its extension must be `.xlsm`. The program refuses to overwrite the template or
any existing file. It creates a separate, invisible Excel instance, disables
macros and events, prevents external workbook link updates, opens the template
read-only, saves a new file, and closes only the instance it created. It does not
operate on Excel instances the user already has open.
If Excel is temporarily busy and rejects a COM call while opening, changing
calculation mode, saving, or closing, the program retries for up to 30 seconds.
Other errors fail immediately. Excel itself may be affected by local add-ins,
Protected View, or organizational policies.

## Excel/VBA Analysis Document

The original workbook's button call chain, JSON-to-cell mappings, VBA excerpt
notes, and differences between the standalone program and the original macro
have moved to [excel_vba.md (Chinese only)](excel_vba.md).
