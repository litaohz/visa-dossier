<#
.SYNOPSIS
  Build cross-platform UTF-8 ZIP packages (Full Dossier + Incremental Supplement) with automatic audit.
.DESCRIPTION
  Uses .NET System.IO.Compression with explicit UTF-8 entry encoding and forward-slash '/'
  entry separators so Chinese filenames extract cleanly on both Windows and macOS.
  Automatically excludes local workbench files (HTML/JS/state JSON/reference folders) and verifies
  archive integrity after creation.
#>
[CmdletBinding()]
param(
  [Parameter(Mandatory = $true)]
  [string]$SourceDir,

  [Parameter(Mandatory = $true)]
  [string]$FullZipPath,

  [string]$SupplementZipPath = "",

  [string[]]$SupplementFiles = @(),

  [string]$ManifestName = "00_材料清单与递交说明.txt",

  [string]$IncludePattern = "^(00|[0-9]{2}[a-z]?_)",

  [switch]$EnsureManifestBom
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

if (-not (Test-Path -LiteralPath $SourceDir)) {
  throw "SourceDir not found: $SourceDir"
}
$resolvedSrc = (Resolve-Path -LiteralPath $SourceDir).ProviderPath

$manifestPath = Join-Path $resolvedSrc $ManifestName
if ($EnsureManifestBom -and (Test-Path -LiteralPath $manifestPath)) {
  $rawBytes = [System.IO.File]::ReadAllBytes($manifestPath)
  $hasBom = ($rawBytes.Length -ge 3 -and $rawBytes[0] -eq 0xEF -and $rawBytes[1] -eq 0xBB -and $rawBytes[2] -eq 0xBF)
  if (-not $hasBom) {
    $withBom = New-Object byte[] ($rawBytes.Length + 3)
    $withBom[0] = 0xEF; $withBom[1] = 0xBB; $withBom[2] = 0xBF
    [Array]::Copy($rawBytes, 0, $withBom, 3, $rawBytes.Length)
    [System.IO.File]::WriteAllBytes($manifestPath, $withBom)
  }
}

$excludedExtensions = @('.zip', '.html', '.htm', '.js', '.mjs', '.ps1', '.json')

function New-VerifiedUtf8Zip {
  param(
    [string]$ZipOutPath,
    [System.IO.FileInfo[]]$FileItems
  )
  if ($FileItems.Count -eq 0) {
    throw "Cannot create empty ZIP archive: $ZipOutPath"
  }

  $parentDir = Split-Path -Parent $ZipOutPath
  if ($parentDir -and -not (Test-Path -LiteralPath $parentDir)) {
    New-Item -ItemType Directory -Path $parentDir -Force | Out-Null
  }
  if (Test-Path -LiteralPath $ZipOutPath) {
    Remove-Item -LiteralPath $ZipOutPath -Force
  }

  $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
  $archive = [System.IO.Compression.ZipFile]::Open($ZipOutPath, [System.IO.Compression.ZipArchiveMode]::Create, $utf8NoBom)
  try {
    foreach ($item in $FileItems) {
      # Normalize entry name to forward slashes for macOS/Linux/Windows compatibility
      $entryName = ($item.Name -replace '\\', '/')
      [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
        $archive,
        $item.FullName,
        $entryName,
        [System.IO.Compression.CompressionLevel]::Optimal
      ) | Out-Null
    }
  } finally {
    $archive.Dispose()
  }

  # Re-open and audit the created ZIP
  $readArchive = [System.IO.Compression.ZipFile]::Open($ZipOutPath, [System.IO.Compression.ZipArchiveMode]::Read, $utf8NoBom)
  try {
    $entries = @($readArchive.Entries)
    if ($entries.Count -ne $FileItems.Count) {
      throw "ZIP entry count mismatch in ${ZipOutPath}: expected $($FileItems.Count), got $($entries.Count)."
    }
    foreach ($e in $entries) {
      if ($e.FullName.Contains('\')) {
        throw "Backslash path separator detected in ZIP entry: $($e.FullName)"
      }
      if ($e.Length -le 0) {
        throw "Zero-byte entry detected in ZIP archive: $($e.FullName)"
      }
      $ext = [System.IO.Path]::GetExtension($e.FullName).ToLowerInvariant()
      if ($excludedExtensions -contains $ext) {
        throw "Non-submission workbench/archive file leaked into ZIP: $($e.FullName)"
      }
    }
    $zipFileInfo = Get-Item -LiteralPath $ZipOutPath
    return [ordered]@{
      zipPath    = $zipFileInfo.FullName
      sizeBytes  = $zipFileInfo.Length
      entryCount = $entries.Count
      entries    = @($entries | ForEach-Object { $_.FullName })
    }
  } finally {
    $readArchive.Dispose()
  }
}

$allCandidates = Get-ChildItem -LiteralPath $resolvedSrc -File |
  Where-Object {
    $ext = $_.Extension.ToLowerInvariant()
    ($excludedExtensions -notcontains $ext) -and ($_.Name -match $IncludePattern)
  } |
  Sort-Object Name

if ($allCandidates.Count -eq 0) {
  throw "No submission files matching pattern '$IncludePattern' found in $resolvedSrc"
}

$fullReport = New-VerifiedUtf8Zip -ZipOutPath $FullZipPath -FileItems $allCandidates

$suppReport = $null
if ($SupplementZipPath -and $SupplementFiles.Count -gt 0) {
  $suppItems = @()
  if (Test-Path -LiteralPath $manifestPath) {
    $suppItems += Get-Item -LiteralPath $manifestPath
  }
  foreach ($name in $SupplementFiles) {
    $candidatePath = if ([System.IO.Path]::IsPathRooted($name)) { $name } else { Join-Path $resolvedSrc $name }
    if (-not (Test-Path -LiteralPath $candidatePath)) {
      throw "Supplement file not found: $candidatePath"
    }
    $fi = Get-Item -LiteralPath $candidatePath
    if ($suppItems.FullName -notcontains $fi.FullName) {
      $suppItems += $fi
    }
  }
  $suppItems = @($suppItems | Sort-Object Name)
  $suppReport = New-VerifiedUtf8Zip -ZipOutPath $SupplementZipPath -FileItems $suppItems
}

[ordered]@{
  ok                = $true
  encoding          = "UTF-8"
  pathSeparator     = "/"
  fullPackage       = $fullReport
  supplementPackage = $suppReport
} | ConvertTo-Json -Depth 5
