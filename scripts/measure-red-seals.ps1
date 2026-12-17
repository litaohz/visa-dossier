<#
.SYNOPSIS
  Detect red official seals and inner table frames on rendered PDF pages and compute A4 PDF coordinates.
.DESCRIPTION
  Scans PNG images using fast .NET LockBits memory buffers, clusters red seal pixels
  (R - max(G,B) > RedDelta), identifies dark low-saturation table/document boundaries,
  converts boxes to bottom-left origin PDF points (default A4: 595.28 x 841.89 pt),
  and recommends a safe single-watermark center inside the document corridor with maximum seal clearance.
#>
[CmdletBinding()]
param(
  [string]$ImagePath = "",

  [string]$ImageDir = "",

  [double]$PageWidthPt = 595.28,

  [double]$PageHeightPt = 841.89,

  [int]$RedDelta = 30,

  [int]$RedMin = 110,

  [int]$DarkMax = 90,

  [int]$StepPx = 2,

  [double]$SafetyPaddingPt = 10.0,

  [double]$WatermarkAngleDeg = 32.0,

  [double]$WatermarkSpanWidthPt = 195.0,

  [double]$WatermarkSpanHeightPt = 24.0,

  [string]$OutJson = ""
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

Add-Type -AssemblyName System.Drawing

$files = @()
if ($ImagePath) {
  if (-not (Test-Path -LiteralPath $ImagePath)) {
    throw "ImagePath not found: $ImagePath"
  }
  $files += Get-Item -LiteralPath $ImagePath
} elseif ($ImageDir) {
  if (-not (Test-Path -LiteralPath $ImageDir)) {
    throw "ImageDir not found: $ImageDir"
  }
  $files += Get-ChildItem -LiteralPath $ImageDir -Filter "*.png" | Sort-Object Name
} else {
  throw "Specify either -ImagePath or -ImageDir."
}

if ($files.Count -eq 0) {
  throw "No PNG files found to analyze."
}

function Test-ObbHitsAabb {
  param(
    [double]$Cx, [double]$Cy,
    [double]$W,  [double]$H,
    [double]$AngleDeg,
    [double]$Ax1, [double]$Ay1, [double]$Ax2, [double]$Ay2
  )
  $rad = $AngleDeg * [Math]::PI / 180.0
  $cos = [Math]::Cos($rad)
  $sin = [Math]::Sin($rad)
  $hw = $W / 2.0
  $hh = $H / 2.0

  # Quick AABB envelope check first
  $envHalfW = [Math]::Abs($hw * $cos) + [Math]::Abs($hh * $sin)
  $envHalfH = [Math]::Abs($hw * $sin) + [Math]::Abs($hh * $cos)
  if (($Cx + $envHalfW) -lt $Ax1 -or ($Cx - $envHalfW) -gt $Ax2 -or
      ($Cy + $envHalfH) -lt $Ay1 -or ($Cy - $envHalfH) -gt $Ay2) {
    return $false
  }

  # Separating Axis Theorem in OBB local axes
  [double[]]$cdx = @(($Ax1 - $Cx), ($Ax2 - $Cx), ($Ax2 - $Cx), ($Ax1 - $Cx))
  [double[]]$cdy = @(($Ay1 - $Cy), ($Ay1 - $Cy), ($Ay2 - $Cy), ($Ay2 - $Cy))
  $minU = [double]::PositiveInfinity; $maxU = [double]::NegativeInfinity
  $minV = [double]::PositiveInfinity; $maxV = [double]::NegativeInfinity
  for ($k = 0; $k -lt 4; $k++) {
    $dx = $cdx[$k]
    $dy = $cdy[$k]
    $u = ($dx * $cos) + ($dy * $sin)
    $v = (0.0 - ($dx * $sin)) + ($dy * $cos)
    if ($u -lt $minU) { $minU = $u }
    if ($u -gt $maxU) { $maxU = $u }
    if ($v -lt $minV) { $minV = $v }
    if ($v -gt $maxV) { $maxV = $v }
  }
  if ($maxU -lt (0.0 - $hw) -or $minU -gt $hw -or $maxV -lt (0.0 - $hh) -or $minV -gt $hh) {
    return $false
  }
  return $true
}

function Get-PointToAabbDistance {
  param([double]$Px, [double]$Py, [double]$X1, [double]$Y1, [double]$X2, [double]$Y2)
  $dx = [Math]::Max([Math]::Max(($X1 - $Px), 0.0), ($Px - $X2))
  $dy = [Math]::Max([Math]::Max(($Y1 - $Py), 0.0), ($Py - $Y2))
  return [Math]::Sqrt(($dx * $dx) + ($dy * $dy))
}

$pageReports = @()
$pageIdx = 0

foreach ($file in $files) {
  $pageIdx++
  $bmp = New-Object System.Drawing.Bitmap($file.FullName)
  try {
    $wPx = $bmp.Width
    $hPx = $bmp.Height
    $rect = New-Object System.Drawing.Rectangle(0, 0, $wPx, $hPx)
    $bmpData = $bmp.LockBits($rect, [System.Drawing.Imaging.ImageLockMode]::ReadOnly, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
    try {
      $stride = [Math]::Abs($bmpData.Stride)
      $byteLen = $stride * $hPx
      $bytes = New-Object byte[] $byteLen
      [System.Runtime.InteropServices.Marshal]::Copy($bmpData.Scan0, $bytes, 0, $byteLen)
    } finally {
      $bmp.UnlockBits($bmpData)
    }

    $gridCols = 40
    $gridRows = 56
    $cellCounts = New-Object 'int[]' ($gridCols * $gridRows)
    $cellMinX = New-Object 'int[]' ($gridCols * $gridRows)
    $cellMinY = New-Object 'int[]' ($gridCols * $gridRows)
    $cellMaxX = New-Object 'int[]' ($gridCols * $gridRows)
    $cellMaxY = New-Object 'int[]' ($gridCols * $gridRows)
    for ($i = 0; $i -lt $cellCounts.Length; $i++) {
      $cellMinX[$i] = $wPx
      $cellMinY[$i] = $hPx
      $cellMaxX[$i] = 0
      $cellMaxY[$i] = 0
    }

    $darkXs = New-Object System.Collections.Generic.List[int]
    $darkYs = New-Object System.Collections.Generic.List[int]

    for ($y = 0; $y -lt $hPx; $y += $StepPx) {
      $rowOffset = $y * $stride
      $gy = [Math]::Min([int]([Math]::Floor(($y * $gridRows) / [double]$hPx)), $gridRows - 1)
      for ($x = 0; $x -lt $wPx; $x += $StepPx) {
        $idx = $rowOffset + ($x * 4)
        $b = [int]$bytes[$idx]
        $g = [int]$bytes[$idx + 1]
        $r = [int]$bytes[$idx + 2]
        $a = [int]$bytes[$idx + 3]
        if ($a -lt 40) { continue }

        $maxGB = [Math]::Max($g, $b)
        if ($r -ge $RedMin -and ($r - $maxGB) -gt $RedDelta) {
          $gx = [Math]::Min([int]([Math]::Floor(($x * $gridCols) / [double]$wPx)), $gridCols - 1)
          $ci = $gy * $gridCols + $gx
          $cellCounts[$ci]++
          if ($x -lt $cellMinX[$ci]) { $cellMinX[$ci] = $x }
          if ($y -lt $cellMinY[$ci]) { $cellMinY[$ci] = $y }
          if ($x -gt $cellMaxX[$ci]) { $cellMaxX[$ci] = $x }
          if ($y -gt $cellMaxY[$ci]) { $cellMaxY[$ci] = $y }
        } else {
          $maxRGB = [Math]::Max($r, $maxGB)
          $minRGB = [Math]::Min($r, [Math]::Min($g, $b))
          if ($maxRGB -lt $DarkMax -and ($maxRGB - $minRGB) -lt 35) {
            $darkXs.Add($x)
            $darkYs.Add($y)
          }
        }
      }
    }

    # Connected components (8-neighbor with 1-cell bridge) over active red cells
    $minCellSamples = [Math]::Max(4, [int](12 / ($StepPx * $StepPx)))
    $visited = New-Object 'bool[]' ($gridCols * $gridRows)
    $seals = @()
    $sealId = 0

    for ($r0 = 0; $r0 -lt $gridRows; $r0++) {
      for ($c0 = 0; $c0 -lt $gridCols; $c0++) {
        $startIdx = $r0 * $gridCols + $c0
        if ($visited[$startIdx] -or $cellCounts[$startIdx] -lt $minCellSamples) { continue }

        $queue = New-Object System.Collections.Generic.Queue[int]
        $queue.Enqueue($startIdx)
        $visited[$startIdx] = $true

        $compSamples = 0
        $px1 = $wPx; $py1 = $hPx; $px2 = 0; $py2 = 0

        while ($queue.Count -gt 0) {
          $cur = $queue.Dequeue()
          $cr = [int][Math]::Floor($cur / $gridCols)
          $cc = $cur % $gridCols
          $compSamples += $cellCounts[$cur]
          if ($cellMinX[$cur] -lt $px1) { $px1 = $cellMinX[$cur] }
          if ($cellMinY[$cur] -lt $py1) { $py1 = $cellMinY[$cur] }
          if ($cellMaxX[$cur] -gt $px2) { $px2 = $cellMaxX[$cur] }
          if ($cellMaxY[$cur] -gt $py2) { $py2 = $cellMaxY[$cur] }

          for ($dr = -2; $dr -le 2; $dr++) {
            for ($dc = -2; $dc -le 2; $dc++) {
              $nr = $cr + $dr; $nc = $cc + $dc
              if ($nr -ge 0 -and $nr -lt $gridRows -and $nc -ge 0 -and $nc -lt $gridCols) {
                $ni = $nr * $gridCols + $nc
                if (-not $visited[$ni] -and $cellCounts[$ni] -ge $minCellSamples) {
                  $visited[$ni] = $true
                  $queue.Enqueue($ni)
                }
              }
            }
          }
        }

        if ($compSamples -ge ($minCellSamples * 2)) {
          $sealId++
          $xMinPt = [Math]::Round(($px1 / [double]$wPx) * $PageWidthPt, 2)
          $xMaxPt = [Math]::Round(($px2 / [double]$wPx) * $PageWidthPt, 2)
          $yMinPt = [Math]::Round($PageHeightPt - (($py2 / [double]$hPx) * $PageHeightPt), 2)
          $yMaxPt = [Math]::Round($PageHeightPt - (($py1 / [double]$hPx) * $PageHeightPt), 2)

          $seals += [ordered]@{
            id           = $sealId
            sampleCount  = $compSamples
            pxBox        = @($px1, $py1, $px2, $py2)
            pdfBox       = @($xMinPt, $yMinPt, $xMaxPt, $yMaxPt)
            paddedPdfBox = @(
              [Math]::Round([Math]::Max(0.0, $xMinPt - $SafetyPaddingPt), 2),
              [Math]::Round([Math]::Max(0.0, $yMinPt - $SafetyPaddingPt), 2),
              [Math]::Round([Math]::Min($PageWidthPt, $xMaxPt + $SafetyPaddingPt), 2),
              [Math]::Round([Math]::Min($PageHeightPt, $yMaxPt + $SafetyPaddingPt), 2)
            )
          }
        }
      }
    }

    # Compute inner document/table frame bounding box (2nd to 98th percentile of dark pixels)
    if ($darkXs.Count -gt 40) {
      $darkXs.Sort()
      $darkYs.Sort()
      $loIdx = [int][Math]::Floor($darkXs.Count * 0.02)
      $hiIdx = [int][Math]::Min($darkXs.Count - 1, [Math]::Ceiling($darkXs.Count * 0.98))
      $tx1Px = $darkXs[$loIdx]; $tx2Px = $darkXs[$hiIdx]
      $ty1Px = $darkYs[$loIdx]; $ty2Px = $darkYs[$hiIdx]
      $tableBoxPt = @(
        [Math]::Round(($tx1Px / [double]$wPx) * $PageWidthPt, 2),
        [Math]::Round($PageHeightPt - (($ty2Px / [double]$hPx) * $PageHeightPt), 2),
        [Math]::Round(($tx2Px / [double]$wPx) * $PageWidthPt, 2),
        [Math]::Round($PageHeightPt - (($ty1Px / [double]$hPx) * $PageHeightPt), 2)
      )
    } else {
      $tableBoxPt = @(
        [Math]::Round($PageWidthPt * 0.12, 2),
        [Math]::Round($PageHeightPt * 0.12, 2),
        [Math]::Round($PageWidthPt * 0.88, 2),
        [Math]::Round($PageHeightPt * 0.88, 2)
      )
    }

    # Recommend single-watermark center inside table interior with zero seal collision
    $tw = [Math]::Max(80.0, $tableBoxPt[2] - $tableBoxPt[0])
    $th = [Math]::Max(80.0, $tableBoxPt[3] - $tableBoxPt[1])
    $candXMin = $tableBoxPt[0] + [Math]::Min(90.0, $tw * 0.25)
    $candXMax = $tableBoxPt[2] - [Math]::Min(90.0, $tw * 0.25)
    if ($candXMin -gt $candXMax) { $candXMin = ($tableBoxPt[0] + $tableBoxPt[2]) / 2.0; $candXMax = $candXMin }
    $candYMin = $tableBoxPt[1] + [Math]::Min(70.0, $th * 0.20)
    $candYMax = $tableBoxPt[3] - [Math]::Min(70.0, $th * 0.20)
    if ($candYMin -gt $candYMax) { $candYMin = ($tableBoxPt[1] + $tableBoxPt[3]) / 2.0; $candYMax = $candYMin }

    $midX = ($tableBoxPt[0] + $tableBoxPt[2]) / 2.0
    $midY = ($tableBoxPt[1] + $tableBoxPt[3]) / 2.0

    $bestScore = [double]::NegativeInfinity
    $bestPt = @([Math]::Round($midX, 2), [Math]::Round($midY, 2))
    $bestClearance = 999.0
    $foundSafe = $false

    for ($si = 0; $si -le 12; $si++) {
      $cx = if ($candXMax -eq $candXMin) { $candXMin } else { $candXMin + ($candXMax - $candXMin) * ($si / 12.0) }
      for ($sj = 0; $sj -le 16; $sj++) {
        $cy = if ($candYMax -eq $candYMin) { $candYMin } else { $candYMin + ($candYMax - $candYMin) * ($sj / 16.0) }

        $collision = $false
        $minDist = 999.0
        foreach ($s in $seals) {
          $pb = $s.paddedPdfBox
          if (Test-ObbHitsAabb -Cx $cx -Cy $cy -W $WatermarkSpanWidthPt -H $WatermarkSpanHeightPt -AngleDeg $WatermarkAngleDeg -Ax1 $pb[0] -Ay1 $pb[1] -Ax2 $pb[2] -Ay2 $pb[3]) {
            $collision = $true
            break
          }
          $rb = $s.pdfBox
          $d = Get-PointToAabbDistance -Px $cx -Py $cy -X1 $rb[0] -Y1 $rb[1] -X2 $rb[2] -Y2 $rb[3]
          if ($d -lt $minDist) { $minDist = $d }
        }
        if ($collision) { continue }

        $centerPenalty = ([Math]::Abs($cx - $midX) * 0.25) + ([Math]::Abs($cy - $midY) * 0.25)
        $score = [Math]::Min($minDist, 160.0) - $centerPenalty
        if ($score -gt $bestScore) {
          $bestScore = $score
          $bestPt = @([Math]::Round($cx, 2), [Math]::Round($cy, 2))
          $bestClearance = [Math]::Round($minDist, 2)
          $foundSafe = $true
        }
      }
    }

    $pageReports += [ordered]@{
      pageIndex            = $pageIdx
      file                 = $file.Name
      imageSizePx          = @($wPx, $hPx)
      pageSizePt           = @($PageWidthPt, $PageHeightPt)
      tableFramePdfBox     = $tableBoxPt
      sealCount            = $seals.Count
      seals                = $seals
      recommendedWatermark = [ordered]@{
        safeFound          = $foundSafe
        centerPt           = $bestPt
        angleDeg           = $WatermarkAngleDeg
        spanPt             = @($WatermarkSpanWidthPt, $WatermarkSpanHeightPt)
        minSealClearancePt = if ($seals.Count -eq 0) { $null } else { $bestClearance }
      }
    }
  } finally {
    $bmp.Dispose()
  }
}

$summary = [ordered]@{
  pageSizePt = @($PageWidthPt, $PageHeightPt)
  thresholds = [ordered]@{
    redDelta        = $RedDelta
    redMin          = $RedMin
    darkMax         = $DarkMax
    safetyPaddingPt = $SafetyPaddingPt
  }
  pages = $pageReports
}

$jsonOut = $summary | ConvertTo-Json -Depth 6
if ($OutJson) {
  $parent = Split-Path -Parent $OutJson
  if ($parent -and -not (Test-Path -LiteralPath $parent)) {
    New-Item -ItemType Directory -Path $parent -Force | Out-Null
  }
  [System.IO.File]::WriteAllText($OutJson, $jsonOut, (New-Object System.Text.UTF8Encoding($false)))
}
Write-Output $jsonOut
