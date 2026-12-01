# How JSON Checklist Import Actually Works

English | [简体中文](README.zh-CN.md)

The web version is in `web`. It automatically discovers Azure services and
architecture topics in the upstream repository, downloads JSON by service and
language, and displays and filters checklists. It supports local conversion from
Traditional to Simplified Chinese and stores review statuses and comments in the
browser by service and GUID, without depending on Excel.
For startup and usage instructions, see the [web guide (Chinese)](web/README.zh-CN.md).

This analysis covers the VBA embedded in `..\review_checklist.xlsm`, not the
adjacent `Sheet1.vb`: they are different versions. The workbook currently displays
version **v1.5.4**, with 21 columns from A:U. The older source file beside it has
only 18 columns; copying its logic directly would misalign the data.

## 1. How the Button Runs

Inside the workbook ZIP, `xl/drawings/vmlDrawing1.vml` binds
"Import checklist from JSON" to `[0]!Sheet1.import_checklist`.
The complete call chain is:

```text
import_checklist
  └─ import_checklist_fromfile(json_file, "")
       ├─ get_user_input                 Cache existing review records
       ├─ ShowColumns("all")             Local-file mode, metadata_col_offset = 0
       ├─ ADODB.Stream                   Read JSON as UTF-8
       ├─ JsonConverter.ParseJson        Convert to Dictionary / Collection
       └─ import_checklist_fromvariable(json_object, source, 10, ...)
            ├─ ClearColumnFilters
            ├─ DisableStuff              Pause calculation and screen updates
            ├─ Update metadata, status, yesno
            ├─ Iterate over items
            │    └─ update_row
            │         ├─ get_object_property
            │         ├─ get_user_input_from_guid
            │         ├─ Range(...).Value = newrow
            │         └─ Hyperlinks.Add
            ├─ Clear leftover detail rows
            ├─ Update categories, waf, severities
            └─ EnableStuff               Restore automatic calculation and screen updates
```

This local import path does not download files, send telemetry, or execute
imported Graph queries; it only writes query text into cells. The original button
does not save the workbook automatically; the user saves it.
`ShowColumns("all")` actually only unhides A:E and keeps K (AMMP) hidden;
it does not show every column.

## 2. How JSON Populates Cells

The original order of `items` determines the Excel row order. The first item is
written to row **10**, without sorting or finding and overwriting an existing row
by ID. Each item becomes a 21-element `newrow`, written to A:U in one operation;
hyperlinks are then added separately to L and M.

| Checklist column | JSON field / rule |
|---|---|
| A / ID | `id` |
| B / Design Area | `category` |
| C / Sub Area | `subcategory` |
| D / WAF Pillar | `waf` |
| E / Service | `service` |
| F / Checklist item | `text` |
| G / Description | `description` |
| H / Severity | `severity` |
| I / Status | Restore the previous status for the same GUID first; otherwise use `status` or `status.name`, then the default status |
| J / Comment | Restore the previous comment for the same GUID first; otherwise use `comments` |
| K / AMMP | Intended to convert Boolean `ammp` to localized Yes/No; the original implementation has the defect described below |
| L / More info | `link`, with display text `More info` |
| M / Training | `training`, with display text `Training` |
| N / Graph Query | `graph`, falling back to `graph_success` when empty |
| O / GUID | `guid` |
| P:T | Numeric weights: `security`, `cost`, `scale`, `simple`, `ha` |
| U / Source File | Reads `checklist`; intended to fall back to the local JSON path when missing, but the original implementation has the defect described below |

The original macro does not create a hyperlink if its URL is empty or at least
256 characters long; the standalone program preserves this restriction.
Missing text fields become empty strings; strings ending in `nbsp` are also
treated as blank. Import does not generate missing IDs or GUIDs, nor does it
generate category lists automatically from the detail items.

| JSON section | Destination |
|---|---|
| `metadata.name` | `Checklist!A6` |
| `metadata.state` | `Checklist!A7` |
| `metadata.waf` | `Checklist!C7` |
| `metadata.timestamp` | `Checklist!B8` |
| `status[].name` / `.description` | `Values!B2:B...` / `J2:J...` |
| `yesno[].name` | `Values!M2:M...`; the first two entries represent Yes and No |
| `categories[].name` | `Values!C2:C...` |
| `waf[].name` | `Values!L2:L...` |
| `severities[].name` | `Values!A2:A...` |

Values is a hidden helper sheet used by existing dropdown validation, formulas,
and dashboards. The import function does not rebuild dashboards or data
validation rules. Missing optional lists retain the template's existing values.
The default status is the name of the first JSON `status` entry, or
`Not verified` if none is supplied. All lists, including `items`, accept both
ordinary arrays and the consecutively numbered objects found in translation
files: `{"0": {...}, "1": {...}}`.

### Preserving Existing Statuses and Comments

The original macro first scans the old sheet, starting at row 10 and stopping
when column B is empty or the row number reaches 2000. It saves
`GUID -> (Status, Comment)` only for records with a nonempty comment or a status
different from the old `Values!B2`. When importing new items, it matches GUIDs
case-insensitively. A match restores both the previous status and comment,
overriding the JSON review record as a pair. Reordering items therefore does not
affect matching, but changing a GUID prevents restoration. For duplicate GUIDs,
the first saved record is used.

## 3. Original Code and Standalone Program

- `original_vba\ChecklistImport.bas`: relevant constants, global variables, and
  the local import call chain **actually extracted** from this XLSM, preserving
  its original logic and defects.
- `original_vba\JsonConverter.bas`: the JSON parser module actually extracted
  from this XLSM.
- `Import-Checklist.ps1`: a command-line implementation of the workflow above.

The VBA excerpts are provenance references, not programs that run by
double-clicking. Unqualified `Cells` / `Range`, `ThisWorkbook`, and `Selection`
depend on the Excel host and active sheet; the code also depends on Microsoft
Scripting Runtime. You do not need to import these VBA modules back into the
workbook. Run the PowerShell program below instead.

### Running the Program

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

Then run the import. The template path below is only an example; replace it with
the actual path to your local `.xlsm` file:

```powershell
pwsh -NoProfile -File .\Import-Checklist.ps1 `
  -JsonPath .\aks_checklist.zh-Hant.json `
  -TemplatePath "D:\HandsOn\review-checklists\spreadsheet\review_checklist.xlsm" `
  -OutputPath .\review_checklist_aks_imported.xlsm
```

| Parameter | Meaning |
|---|---|
| `JsonPath` | Local JSON file to import |
| `TemplatePath` | Existing Excel `.xlsm` template; replace with the actual path |
| `OutputPath` | Path for the new `.xlsm` file; it must not already exist, and the original template is not modified |

To download another language, replace `zh-Hant` in both the URL and JSON filename
with `en`, `ja`, `ko`, `es`, or `pt`. The upstream repository has no Simplified
Chinese file.

If `TemplatePath` is omitted, the script looks for `review_checklist.xlsm` in the
parent of its own directory. This project does not include the template, so
specifying the path explicitly is recommended. To preserve an existing review,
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

### Explicit Differences from the Original Macro

1. **Fixes inconsistent source fields.** The original array branch supplies
   `source`, but `update_row` reads `checklist`, often leaving column U empty.
   The standalone version consistently reads `checklist` and writes the actual
   full JSON path when it is missing.
2. **Fixes ignored numbers and Booleans.** The original `get_object_property`
   retains only strings or nested object fields; JSON numbers and Booleans
   return empty strings. As a result, numeric P:T weights are lost, and Boolean
   AMMP values cannot pass the subsequent `vbBoolean` check. The standalone
   version reads Booleans directly and supports both JSON numbers and numeric
   strings for weights.
3. **Fully clears leftover data.** The original cleanup stops at the first
   empty record and does not clear P:U. Some Values cleanup also checks the
   active sheet for emptiness incorrectly. The standalone version clears the
   entire old detail used range A:U and old hyperlinks, plus old values and status
   descriptions for supplied lists, without removing formatting.
4. **Preserves review records more reliably.** It scans the entire old detail
   used range, without a 2000-row limit or stopping at intermediate blank rows.
   Empty GUIDs are excluded from restoration to prevent unrelated unidentified
   items from matching.
5. **Fails explicitly instead of reporting partial success.** It validates the
   JSON structure, consecutive numbering, and template column headers before
   importing. No output file is published on error. Other buttons, such as
   multiple-checklist merging, WAF filtering, and online downloads, are not
   implemented. This tool limits imports to 4990 items (rows 10–4999) to stay
   within the original import function's row-5000 cleanup boundary; that boundary
   does not actually limit the original macro's write loop.
6. **Writes text as text.** It preserves leading zeros in IDs and prevents JSON
   text starting with `=` from being executed as Excel formulas. P:T weights
   remain numeric. It uses Excel itself to save the new file rather than
   rewriting it with openpyxl, preserving workbook objects such as macros,
   form buttons, and charts.
