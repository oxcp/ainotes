#requires -Version 7.0
<#
.SYNOPSIS
Imports a local JSON checklist into a new copy of review_checklist.xlsm.
.PARAMETER TemplatePath
Path to an existing .xlsm template. Defaults to review_checklist.xlsm
in the directory containing Import-Checklist.ps1.
.EXAMPLE
pwsh -File .\Import-Checklist.ps1 -JsonPath .\checklist.json -OutputPath .\imported.xlsm
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string] $JsonPath,

    [Parameter(Mandatory)]
    [string] $OutputPath,

    [string] $TemplatePath = (Join-Path $PSScriptRoot 'review_checklist.xlsm')
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

function Invoke-ExcelCommand {
    param([scriptblock] $Action)

    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($true) {
        try {
            return & $Action
        }
        catch {
            $exception = $_.Exception
            $busy = $false
            while ($null -ne $exception) {
                if ($exception.HResult -in @(-2147418111, -2147417846)) {
                    $busy = $true
                    break
                }
                $exception = $exception.InnerException
            }
            if (-not $busy -or $timer.Elapsed.TotalSeconds -ge 30) { throw }
            Start-Sleep -Milliseconds 250
        }
    }
}

function Get-JsonEntries {
    param($Value, [string] $Name)

    if ($Value -is [System.Collections.IDictionary]) {
        for ($i = 0; $i -lt $Value.Count; $i++) {
            $key = [string] $i
            if (-not $Value.Contains($key)) {
                throw "'$Name' must have consecutive keys starting at '0'."
            }
            if ($Value[$key] -isnot [System.Collections.IDictionary]) {
                throw "'$Name[$key]' must be an object."
            }
            $Value[$key]
        }
    }
    elseif ($Value -is [System.Collections.IList]) {
        foreach ($entry in $Value) {
            if ($entry -isnot [System.Collections.IDictionary]) {
                throw "Each entry in '$Name' must be an object."
            }
            $entry
        }
    }
    else {
        throw "'$Name' must be an array or an object with numbered keys."
    }
}

function Get-JsonText {
    param([System.Collections.IDictionary] $Item, [string] $Name)

    $value = $Item[$Name]
    if ($Name -eq 'status' -and $value -is [System.Collections.IDictionary]) {
        $value = $value['name']
    }
    if ($value -isnot [string] -or $value.EndsWith('nbsp', [StringComparison]::Ordinal)) {
        return ''
    }
    return $value
}

function Set-TextCell {
    param($Sheet, [int] $Row, [int] $Column, [string] $Text)

    $cell = $Sheet.Cells.Item($Row, $Column)
    $cell.NumberFormat = '@'
    $cell.Value2 = $Text
}

function Set-ValueList {
    param($Sheet, [object[]] $Entries, [int] $Column, [int] $LastRow)

    $range = $Sheet.Range($Sheet.Cells.Item(2, $Column), $Sheet.Cells.Item($LastRow, $Column))
    $range.ClearContents()
    if ($Entries.Count -gt 0) {
        $data = [object[,]]::new($Entries.Count, 1)
        for ($i = 0; $i -lt $Entries.Count; $i++) {
            $data[$i, 0] = Get-JsonText $Entries[$i] 'name'
        }
        $target = $Sheet.Cells.Item(2, $Column).Resize($Entries.Count, 1)
        $target.NumberFormat = '@'
        $target.Value2 = $data
    }
}

function Add-ChecklistLink {
    param($Sheet, [int] $Row, [int] $Column, [string] $Address, [string] $Label)

    if ($Address.Length -gt 0 -and $Address.Length -lt 256) {
        $cell = $Sheet.Cells.Item($Row, $Column)
        [void] $Sheet.Hyperlinks.Add($cell, $Address, '', $Address, $Label)
    }
}

$jsonFile = (Resolve-Path -LiteralPath $JsonPath).ProviderPath
$templateFile = (Resolve-Path -LiteralPath $TemplatePath).ProviderPath
$outputFile = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputPath)
if ([IO.Path]::GetExtension($templateFile) -ine '.xlsm' -or
    [IO.Path]::GetExtension($outputFile) -ine '.xlsm') {
    throw 'TemplatePath and OutputPath must use the .xlsm extension.'
}
if ($outputFile -ieq $templateFile -or (Test-Path -LiteralPath $outputFile)) {
    throw 'OutputPath must be a new file, not the template or an existing file.'
}
$outputDirectory = Split-Path -Parent $outputFile
if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
    throw "Output directory does not exist: $outputDirectory"
}

$document = Get-Content -LiteralPath $jsonFile -Raw -Encoding utf8 |
    ConvertFrom-Json -AsHashtable -Depth 100
if ($document -isnot [System.Collections.IDictionary] -or -not $document.Contains('items')) {
    throw "The JSON root must be an object containing 'items'."
}
$items = @(Get-JsonEntries $document['items'] 'items')
if ($items.Count -gt 4990) {
    throw 'This template supports at most 4990 imported items (rows 10 through 4999).'
}
if ($document.Contains('metadata') -and
    $document['metadata'] -isnot [System.Collections.IDictionary]) {
    throw "'metadata' must be an object."
}
$lists = @{}
foreach ($name in @('status', 'yesno', 'categories', 'waf', 'severities')) {
    if ($document.Contains($name)) {
        $lists[$name] = @(Get-JsonEntries $document[$name] $name)
        if ($lists[$name].Count -gt 4998) {
            throw "'$name' has too many entries for this template."
        }
        foreach ($entry in $lists[$name]) {
            if ($entry['name'] -isnot [string]) {
                throw "Each entry in '$name' must contain a string 'name'."
            }
        }
    }
}

$excel = $null
$workbooks = $null
$book = $null
$sheet = $null
$values = $null
$temporaryFile = Join-Path $outputDirectory ('.checklist-import-' + [guid]::NewGuid() + '.xlsm')
try {
    $excel = New-Object -ComObject Excel.Application
    $excel.Visible = $false
    $excel.DisplayAlerts = $false
    $excel.AutomationSecurity = 3 # msoAutomationSecurityForceDisable
    $excel.EnableEvents = $false
    $excel.ScreenUpdating = $false
    $excel.AskToUpdateLinks = $false
    $workbooks = $excel.Workbooks
    $book = Invoke-ExcelCommand { $workbooks.Open($templateFile, 0, $true) }
    Invoke-ExcelCommand { $excel.Calculation = -4135 } # xlCalculationManual
    $sheet = $book.Worksheets.Item('Checklist')
    $values = $book.Worksheets.Item('Values')
    if ([string] $sheet.Cells.Item(9, 6).Value2 -cne 'Checklist item' -or
        [string] $sheet.Cells.Item(9, 15).Value2 -cne 'GUID' -or
        [string] $sheet.Cells.Item(9, 21).Value2 -cne 'Source File') {
        throw 'Unexpected template layout: expected Checklist item=F9, GUID=O9, Source File=U9.'
    }

    $lastRow = [Math]::Max(10, $sheet.UsedRange.Row + $sheet.UsedRange.Rows.Count - 1)
    $oldData = $sheet.Range("A10:U$lastRow").Value2
    $oldDefaultStatus = [string] $values.Cells.Item(2, 2).Value2
    $savedInput = [Collections.Generic.Dictionary[string, object]]::new([StringComparer]::OrdinalIgnoreCase)
    for ($r = 1; $r -le $oldData.GetLength(0); $r++) {
        $guid = [string] $oldData[$r, 15]
        $category = [string] $oldData[$r, 2]
        $status = [string] $oldData[$r, 9]
        $comments = [string] $oldData[$r, 10]
        if ($guid -and $category -and ($comments -or $status -cne $oldDefaultStatus) -and
            -not $savedInput.ContainsKey($guid)) {
            $savedInput.Add($guid, @($status, $comments))
        }
    }

    $sheet.AutoFilterMode = $false
    $sheet.Range('A9:U9').AutoFilter() | Out-Null
    $sheet.Range('A:E').EntireColumn.Hidden = $false
    $sheet.Range('K:K').EntireColumn.Hidden = $true
    foreach ($address in @('A6', 'A7', 'C7', 'B8', 'D6', 'D7', 'F7', 'E8')) {
        $sheet.Range($address).ClearContents()
    }
    if ($document.Contains('metadata')) {
        $metadata = $document['metadata']
        Set-TextCell $sheet 6 1 (Get-JsonText $metadata 'name')
        Set-TextCell $sheet 7 1 (Get-JsonText $metadata 'state')
        Set-TextCell $sheet 7 3 (Get-JsonText $metadata 'waf')
        Set-TextCell $sheet 8 2 (Get-JsonText $metadata 'timestamp')
    }

    $valueLastRow = [Math]::Max(2, $values.UsedRange.Row + $values.UsedRange.Rows.Count - 1)
    $listColumns = @{ status = 2; yesno = 13; categories = 3; waf = 12; severities = 1 }
    foreach ($name in $listColumns.Keys) {
        if ($lists.ContainsKey($name)) {
            Set-ValueList $values $lists[$name] $listColumns[$name] $valueLastRow
        }
    }
    if ($lists.ContainsKey('status')) {
        $values.Range("J2:J$valueLastRow").ClearContents()
        for ($i = 0; $i -lt $lists['status'].Count; $i++) {
            Set-TextCell $values ($i + 2) 10 (Get-JsonText $lists['status'][$i] 'description')
        }
    }
    $defaultStatus = 'Not verified'
    if ($lists.ContainsKey('status') -and $lists['status'].Count -gt 0) {
        $firstStatus = Get-JsonText $lists['status'][0] 'name'
        if ($firstStatus) { $defaultStatus = $firstStatus }
    }
    $yesLabel = [string] $values.Cells.Item(2, 13).Value2
    $noLabel = [string] $values.Cells.Item(3, 13).Value2

    $clearLastRow = [Math]::Max($lastRow, $items.Count + 9)
    $dataRange = $sheet.Range("A10:U$clearLastRow")
    $dataRange.Hyperlinks.Delete()
    $dataRange.ClearContents()
    $restoredCount = 0
    if ($items.Count -gt 0) {
        $data = [object[,]]::new($items.Count, 21)
        $textFields = @{
            0 = 'id'; 1 = 'category'; 2 = 'subcategory'; 3 = 'waf'; 4 = 'service'
            5 = 'text'; 6 = 'description'; 7 = 'severity'; 14 = 'guid'
        }
        $modifierFields = @('security', 'cost', 'scale', 'simple', 'ha')
        for ($i = 0; $i -lt $items.Count; $i++) {
            $item = $items[$i]
            foreach ($column in $textFields.Keys) {
                $data[$i, $column] = Get-JsonText $item $textFields[$column]
            }
            $status = Get-JsonText $item 'status'
            $data[$i, 8] = if ($status) { $status } else { $defaultStatus }
            $data[$i, 9] = Get-JsonText $item 'comments'
            $guid = Get-JsonText $item 'guid'
            if ($guid -and $savedInput.ContainsKey($guid)) {
                $data[$i, 8] = $savedInput[$guid][0]
                $data[$i, 9] = $savedInput[$guid][1]
                $restoredCount++
            }
            if ($item['ammp'] -is [bool]) {
                $data[$i, 10] = if ($item['ammp']) { $yesLabel } else { $noLabel }
            }
            $graph = Get-JsonText $item 'graph'
            $data[$i, 13] = if ($graph) { $graph } else { Get-JsonText $item 'graph_success' }
            $data[$i, 20] = if ($item.Contains('checklist')) {
                Get-JsonText $item 'checklist'
            }
            else {
                $jsonFile
            }
            for ($m = 0; $m -lt $modifierFields.Count; $m++) {
                $number = 0.0
                $raw = $item[$modifierFields[$m]]
                if ($null -ne $raw -and $raw -isnot [bool] -and
                    [double]::TryParse(
                        [Convert]::ToString($raw, [Globalization.CultureInfo]::InvariantCulture),
                        [Globalization.NumberStyles]::Float -bor [Globalization.NumberStyles]::AllowThousands,
                        [Globalization.CultureInfo]::InvariantCulture, [ref] $number
                    ) -and -not [double]::IsNaN($number) -and -not [double]::IsInfinity($number)) {
                    $data[$i, ($m + 15)] = $number
                }
            }
        }
        $endRow = $items.Count + 9
        $target = $sheet.Range("A10:U$endRow")
        # Text format keeps JSON text literal, including leading '=' and zeroes in IDs.
        $target.NumberFormat = '@'
        $sheet.Range("P10:T$endRow").NumberFormat = 'General'
        $target.Value2 = $data
        for ($i = 0; $i -lt $items.Count; $i++) {
            Add-ChecklistLink $sheet ($i + 10) 12 (Get-JsonText $items[$i] 'link') 'More info'
            Add-ChecklistLink $sheet ($i + 10) 13 (Get-JsonText $items[$i] 'training') 'Training'
        }
    }

    Invoke-ExcelCommand { $excel.Calculation = -4105 } # xlCalculationAutomatic
    $book.CheckCompatibility = $false
    Invoke-ExcelCommand { $book.SaveAs($temporaryFile, 52) } # xlOpenXMLWorkbookMacroEnabled
    Invoke-ExcelCommand { $book.Close($false) }
    [void] [Runtime.InteropServices.Marshal]::FinalReleaseComObject($book)
    $book = $null
    [IO.File]::Move($temporaryFile, $outputFile)
    [pscustomobject] @{
        OutputPath = $outputFile
        ItemCount = $items.Count
        RestoredReviewCount = $restoredCount
    }
}
finally {
    try {
        if ($null -ne $book) { Invoke-ExcelCommand { $book.Close($false) } }
    }
    finally {
        try {
            if ($null -ne $excel) { Invoke-ExcelCommand { $excel.Quit() } }
        }
        finally {
            foreach ($comObject in @($values, $sheet, $book, $workbooks, $excel)) {
                if ($null -ne $comObject -and [Runtime.InteropServices.Marshal]::IsComObject($comObject)) {
                    [void] [Runtime.InteropServices.Marshal]::FinalReleaseComObject($comObject)
                }
            }
            [GC]::Collect()
            [GC]::WaitForPendingFinalizers()
            if (Test-Path -LiteralPath $temporaryFile) {
                Remove-Item -LiteralPath $temporaryFile
            }
        }
    }
}
