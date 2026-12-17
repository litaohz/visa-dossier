<#
.SYNOPSIS
  Render PDF pages to high-resolution PNG files using native Windows.Data.Pdf WinRT APIs.
.DESCRIPTION
  Works seamlessly from both PowerShell 7 (pwsh) and Windows PowerShell 5.1 without Python,
  Poppler, or Ghostscript. Marshals configuration via UTF-8 Base64 and invokes Windows
  PowerShell 5.1 with -EncodedCommand to avoid WinRT projection errors and CJK path corruption.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$PdfPath,

  [Parameter(Mandatory = $true)]
  [string]$OutDir,

  [ValidateRange(400, 4800)]
  [int]$RenderWidth = 1600,

  [int[]]$Pages = @(),

  [string]$Prefix = "page-",

  [switch]$CleanFirst,

  [switch]$Quiet
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if (-not (Test-Path -LiteralPath $PdfPath)) {
  throw "PDF file not found: $PdfPath"
}

$resolvedPdf = (Resolve-Path -LiteralPath $PdfPath).ProviderPath
if ($CleanFirst -and (Test-Path -LiteralPath $OutDir)) {
  Remove-Item -LiteralPath $OutDir -Recurse -Force
}
New-Item -ItemType Directory -Path $OutDir -Force | Out-Null
$resolvedOut = (Resolve-Path -LiteralPath $OutDir).ProviderPath

$cfgObj = [ordered]@{
  pdfPath     = $resolvedPdf
  outDir      = $resolvedOut
  renderWidth = $RenderWidth
  pages       = @($Pages)
  prefix      = $Prefix
}
$cfgB64 = [Convert]::ToBase64String([System.Text.Encoding]::UTF8.GetBytes(($cfgObj | ConvertTo-Json -Compress)))

$winPsScript = @"
`$ErrorActionPreference = 'Stop'
`$ProgressPreference = 'SilentlyContinue'
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8

`$cfgJson = [System.Text.Encoding]::UTF8.GetString([Convert]::FromBase64String('$cfgB64'))
`$cfg = `$cfgJson | ConvertFrom-Json

Add-Type -AssemblyName System.Runtime.WindowsRuntime
Add-Type -AssemblyName System.Drawing

`$null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
`$null = [Windows.Data.Pdf.PdfDocument, Windows.Data.Pdf, ContentType = WindowsRuntime]
`$null = [Windows.Data.Pdf.PdfPageRenderOptions, Windows.Data.Pdf, ContentType = WindowsRuntime]
`$null = [Windows.Storage.Streams.InMemoryRandomAccessStream, Windows.Storage.Streams, ContentType = WindowsRuntime]

`$asTaskOp = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  `$_.Name -eq 'AsTask' -and `$_.GetParameters().Count -eq 1 -and
  `$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation``1'
})[0]

`$asTaskAction = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
  `$_.Name -eq 'AsTask' -and `$_.GetParameters().Count -eq 1 -and
  `$_.GetParameters()[0].ParameterType.Name -eq 'IAsyncAction'
})[0]

function Await-Op(`$op, [Type]`$resultType) {
  `$generic = `$asTaskOp.MakeGenericMethod(`$resultType)
  `$task = `$generic.Invoke(`$null, @(`$op))
  `$task.Wait(-1) | Out-Null
  return `$task.Result
}

function Await-Act(`$act) {
  `$task = `$asTaskAction.Invoke(`$null, @(`$act))
  `$task.Wait(-1) | Out-Null
}

`$storageFile = Await-Op ([Windows.Storage.StorageFile]::GetFileFromPathAsync(`$cfg.pdfPath)) ([Windows.Storage.StorageFile])
`$pdfDoc = Await-Op ([Windows.Data.Pdf.PdfDocument]::LoadFromFileAsync(`$storageFile)) ([Windows.Data.Pdf.PdfDocument])
`$totalPages = [int]`$pdfDoc.PageCount

`$targetPages = @()
if (`$cfg.pages -and `$cfg.pages.Count -gt 0) {
  foreach (`$p in `$cfg.pages) {
    `$pi = [int]`$p
    if (`$pi -lt 1 -or `$pi -gt `$totalPages) {
      throw "Requested page `$pi is out of range (1..`$totalPages)."
    }
    `$targetPages += `$pi
  }
} else {
  `$targetPages = 1..`$totalPages
}

`$results = @()
foreach (`$pageNum in `$targetPages) {
  `$page = `$pdfDoc.GetPage([uint32](`$pageNum - 1))
  `$stream = New-Object Windows.Storage.Streams.InMemoryRandomAccessStream
  try {
    `$opts = New-Object Windows.Data.Pdf.PdfPageRenderOptions
    `$opts.DestinationWidth = [uint32]`$cfg.renderWidth
    Await-Act (`$page.RenderToStreamAsync(`$stream, `$opts))

    `$stream.Seek(0)
    `$netStream = [System.IO.WindowsRuntimeStreamExtensions]::AsStreamForRead(`$stream)
    `$outName = "{0}{1:D2}.png" -f `$cfg.prefix, `$pageNum
    `$outFile = Join-Path `$cfg.outDir `$outName

    `$fs = [System.IO.File]::Create(`$outFile)
    try {
      `$netStream.CopyTo(`$fs)
    } finally {
      `$fs.Dispose()
      `$netStream.Dispose()
    }

    `$img = [System.Drawing.Image]::FromFile(`$outFile)
    try {
      `$wPx = `$img.Width
      `$hPx = `$img.Height
    } finally {
      `$img.Dispose()
    }

    `$results += [ordered]@{
      page        = `$pageNum
      totalPages  = `$totalPages
      widthPx     = `$wPx
      heightPx    = `$hPx
      pdfWidthDip = [Math]::Round(`$page.Size.Width, 2)
      pdfHeightDip= [Math]::Round(`$page.Size.Height, 2)
      pngPath     = `$outFile
    }
  } finally {
    `$stream.Dispose()
    `$page.Dispose()
  }
}

[ordered]@{
  pdfPath     = `$cfg.pdfPath
  totalPages  = `$totalPages
  rendered    = `$results
} | ConvertTo-Json -Depth 5
"@

$encodedCmd = [Convert]::ToBase64String([System.Text.Encoding]::Unicode.GetBytes($winPsScript))
$winPsExe = Join-Path $env:SystemRoot "System32\WindowsPowerShell\v1.0\powershell.exe"
if (-not (Test-Path -LiteralPath $winPsExe)) {
  $winPsExe = "powershell.exe"
}

$rawOutput = & $winPsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encodedCmd 2>$null
if ($LASTEXITCODE -ne 0) {
  $errDetail = & $winPsExe -NoProfile -NonInteractive -ExecutionPolicy Bypass -EncodedCommand $encodedCmd 2>&1
  throw "Windows.Data.Pdf rendering failed with exit code $LASTEXITCODE.`n$($errDetail -join "`n")"
}

$jsonText = ($rawOutput -join "`n").Trim()
if (-not $Quiet) {
  Write-Output $jsonText
}
