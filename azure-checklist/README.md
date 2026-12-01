# Azure Checklist Usage Guide

> 🌐 语言 / Language: **English** | [中文](README.zh-CN.md)

The web version is in `web`. It automatically discovers Azure services and
architecture topics in the upstream repository, downloads JSON by service and
language, and displays and filters checklists. It supports local conversion from
Traditional to Simplified Chinese and stores review statuses and comments in the
browser by service and GUID, without depending on Excel.
For startup and usage instructions, see the [web guide (Chinese)](web/README.zh-CN.md).

## Using the Online Version

Open the [Azure Checklist online tool](https://oxcp.github.io/ainotes/azure-checklist/web/index.html)
in your browser. No repository clone, Node.js, or Excel installation is required.

1. Choose the Azure service or architecture topic and checklist language to review. The default service is AKS, and the language follows your browser settings.
2. Browse or filter best-practice checklist items, set review statuses, and add comments.
3. Statuses and comments stay in the current browser. They are not uploaded to GitHub or synchronized across browsers or devices; clearing site data removes them. The online site and locally served pages do not share review records.

The online version still requires access to the GitHub data sources. If the
directory API fails, it uses the browser cache first, then the bundled directory
snapshot if no valid cache is available. Actual checklist items still download
live from upstream. To generate an Excel file for local use, follow the
PowerShell instructions below.

## Running the Web Version Locally

Requires Node.js 20 or later. No npm package installation or build is needed for
normal use. Open PowerShell in this project directory (`azure-checklist`,
containing the `web` subdirectory) and run:

```powershell
node .\web\server.mjs
```

Keep the terminal running and open **http://127.0.0.1:4173** in your browser.

If the port is occupied, run the following in the same PowerShell window:

```powershell
$env:PORT = "4174"
node .\web\server.mjs
```

Then open **http://127.0.0.1:4174**.

The default service is **AKS**. On each page load or refresh, the language follows
the browser's language preferences, falling back to English if none is supported.
Use the dropdowns to change the service or language.

> [!tip]
> The page uses the GitHub API to discover the latest services and languages supported by the data source. Downloading the directory and checklists requires access to `api.github.com` and `raw.githubusercontent.com`.
> - GitHub's public API is rate-limited: unauthenticated requests are typically limited to 60 per hour per public outbound IP address.
> - **Refresh from GitHub** retries the live directory; no GitHub token is needed in the browser.
> Successful directory API responses are validated, used immediately, and saved to the current browser's `localStorage`, replacing the previously cached result.
>
> If the API fails (including HTTP errors, rate limits, network errors, timeouts, or invalid data), the page uses the browser cache first, then the bundled `web/catalog-snapshot.json` if no valid cache is available.
> - The page explicitly reports that the API failed and the latest service and language lists could not be retrieved. It identifies whether the browser cache or the bundled `web/catalog-snapshot.json` is being used.
>
> **The actual checklist items are still downloaded live from the upstream source**, independently of GitHub API calls.

> [!note]
> - Statuses and comments stay in the current browser and **are not uploaded to GitHub.**
> - Press `Ctrl+C` in the terminal to stop the server when finished.

<details>
<summary>For website maintainers</summary>

Maintainers can regenerate the bundled directory from this project directory
using Node.js and an authenticated GitHub CLI (`gh`):

```powershell
node .\web\scripts\update-catalog.mjs
```

Commit and deploy the updated `web/catalog-snapshot.json` with the website.

</details>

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
