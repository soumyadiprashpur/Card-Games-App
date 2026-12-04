# Shared helpers for the emulator acceptance kit (Windows PowerShell 5.1+).
# Dot-source it:  . (Join-Path $PSScriptRoot 'device-helpers.ps1')
# Before dot-sourcing, the caller may set $Serial and $Out; otherwise the
# defaults below apply (emulator-5554, app/build/deviceqa-out/<timestamp>).

$DQRoot = $PSScriptRoot
$DQFixtures = Join-Path $DQRoot 'fixtures'
$DQRepo = (Resolve-Path (Join-Path $DQRoot '..\..')).Path

$DQSerial = 'emulator-5554'
if ($env:DEVICEQA_SERIAL) { $DQSerial = $env:DEVICEQA_SERIAL }
$dqv = Get-Variable -Name Serial -ValueOnly -ErrorAction SilentlyContinue
if ($dqv) { $DQSerial = [string]$dqv }

$DQOut = $null
$dqv = Get-Variable -Name Out -ValueOnly -ErrorAction SilentlyContinue
if ($dqv) { $DQOut = [string]$dqv }
if (!$DQOut) {
  $DQOut = Join-Path $DQRepo ('app\build\deviceqa-out\' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
}
if (![IO.Path]::IsPathRooted($DQOut)) { $DQOut = Join-Path (Get-Location).Path $DQOut }
New-Item -ItemType Directory -Force -Path $DQOut | Out-Null
$DQOut = (Resolve-Path $DQOut).Path

function Resolve-Adb {
  $roots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)
  if ($env:LOCALAPPDATA) { $roots += (Join-Path $env:LOCALAPPDATA 'Android\Sdk') }
  $roots += 'C:\Users\soumy\AppData\Local\Android\Sdk'
  foreach ($root in $roots) {
    if (!$root) { continue }
    $p = Join-Path $root 'platform-tools\adb.exe'
    if (Test-Path -LiteralPath $p) { return $p }
  }
  $cmd = Get-Command adb -ErrorAction SilentlyContinue
  if ($cmd) { return $cmd.Source }
  throw 'adb.exe not found: set ANDROID_HOME to your Android SDK folder'
}

$adb = Resolve-Adb
$pkg = 'com.example.twentynine'
$act = "$pkg/.MainActivity"
$remoteFixture = '/data/local/tmp/cardgame-qa-match.json'
$remoteXml = '/sdcard/cardgame-qa-ui.xml'

# Run adb against the selected device; throws on a non-zero exit code.
function A {
  $eap = $ErrorActionPreference; $ErrorActionPreference = 'Continue'
  & $adb -s $DQSerial @args 2>$null
  $ErrorActionPreference = $eap
  if ($LASTEXITCODE -ne 0) { throw "adb failed (exit $LASTEXITCODE): $args" }
}

# Binary-safe "adb exec-out ... > file" (PowerShell pipes would re-encode bytes).
function Save-ExecOut([string]$file, [string]$command) {
  cmd /c "`"$adb`" -s $DQSerial exec-out $command > `"$file`""
  return $LASTEXITCODE
}

function Out-Path([string]$name) { Join-Path $DQOut $name }

function Snapshot([string]$name) {
  Save-ExecOut (Out-Path "$name.png") 'screencap -p' | Out-Null
}

function Open-App {
  A shell am start -n $act | Out-Null
  Start-Sleep -Milliseconds 1000
}

# Copy a local file into the app's private files/ folder.
function Restore([string]$localPath, [string]$remoteName) {
  if (!(Test-Path -LiteralPath $localPath)) { $localPath = Join-Path $DQFixtures $localPath }
  A push $localPath $remoteFixture | Out-Null
  A shell run-as $pkg cp $remoteFixture "files/$remoteName" | Out-Null
}

function Load-Fixture([string]$name) {
  A shell am force-stop $pkg
  Restore (Join-Path $DQFixtures "$name.json") 'match.json'
  Open-App
}

function Current-State {
  $raw = A exec-out run-as $pkg cat files/match.json
  ($raw -join "`n") | ConvertFrom-Json
}

# --- Back up / restore the player's real match.json + stats.json ---------

function Test-AppFile([string]$name) {
  $list = (A shell run-as $pkg ls files) -join "`n"
  return [bool]($list -split '\s+' | Where-Object { $_ -eq $name })
}

function Get-Sha([string]$path) { (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash }

# Pulls files/<name> into the out folder. Returns @{Name;Exists;Path;Hash}.
function Backup-AppFile([string]$name) {
  $path = Out-Path "backup-$name"
  if (!(Test-AppFile $name)) {
    Write-Host "Backup: files/$name does not exist on the device (will stay absent)"
    return @{ Name = $name; Exists = $false; Path = $path; Hash = $null }
  }
  $code = Save-ExecOut $path "run-as $pkg cat files/$name"
  if ($code -ne 0 -or !(Test-Path -LiteralPath $path) -or (Get-Item -LiteralPath $path).Length -eq 0) {
    throw "Could not back up files/$name"
  }
  $hash = Get-Sha $path
  Write-Host "Backup: files/$name -> $path ($hash)"
  return @{ Name = $name; Exists = $true; Path = $path; Hash = $hash }
}

# Puts a backup back (or deletes the file if it did not exist) and verifies
# the device copy by SHA-256. Throws when the check fails.
function Restore-AppFile($backup) {
  $name = $backup.Name
  if (!$backup.Exists) {
    A shell run-as $pkg rm -f "files/$name" | Out-Null
    if (Test-AppFile $name) { throw "files/$name should be absent but still exists" }
    "Restore: files/$name removed (it did not exist before)"
    return
  }
  Restore $backup.Path $name
  $check = Out-Path "restored-$name"
  Save-ExecOut $check "run-as $pkg cat files/$name" | Out-Null
  $hash = Get-Sha $check
  if ($hash -ne $backup.Hash) { throw "files/$name hash mismatch after restore ($hash vs $($backup.Hash))" }
  "Restore: files/$name verified ($hash)"
}

# --- UI tree helpers ------------------------------------------------------

function Read-UI([string]$tag) {
  # uiautomator returns "null root node" while a window resizes or rotates
  # (wm size / user-rotation); keep retrying for about 6 s before giving up.
  for ($i = 0; $i -lt 12; $i++) {
    $status = ''
    try { $status = A shell uiautomator dump $remoteXml } catch { $status = '' }
    if ($status -match 'dumped') {
      $raw = (A shell cat $remoteXml) -join "`n"
      if ($tag) { [IO.File]::WriteAllText((Out-Path "$tag.xml"), $raw) }
      return [xml]$raw
    }
    Start-Sleep -Milliseconds 500
  }
  throw 'Could not capture the emulator UI tree'
}

function Tap-Label([xml]$ui, [string]$label) {
  $node = @($ui.SelectNodes('//*[@text!="" or @content-desc!=""]')) | Where-Object {
    $_.text -eq $label -or $_.'content-desc' -eq $label -or
    (([string]$_.'content-desc') -split "\n")[0] -eq $label
  } | Select-Object -First 1
  if (!$node) { throw "Missing label: $label" }
  $xy = @([regex]::Matches($node.bounds, '\d+') | ForEach-Object { [int]$_.Value })
  $x = [int](($xy[0] + $xy[2]) / 2)
  $y = [int](($xy[1] + $xy[3]) / 2)
  "Tap $label at $x,$y"
  A shell input tap $x $y
}

function Require-Labels([xml]$ui, [string[]]$labels) {
  foreach ($label in $labels) {
    $found = @($ui.SelectNodes('//*[@text!="" or @content-desc!=""]')) | Where-Object {
      $_.text -eq $label -or $_.'content-desc' -like "*$label*"
    } | Select-Object -First 1
    if (!$found) { throw "Missing visible label: $label" }
    "Visible: $label"
  }
}

function Orientation([int]$angle) {
  A shell wm user-rotation lock $angle
  Start-Sleep -Milliseconds 1000
  # A slow emulator can take several seconds to relayout after a rotation;
  # wait (up to ~12 s) until the UI tree's root is laid out the new way, so a
  # following screenshot does not catch the old orientation.
  $wantWide = ($angle % 2) -eq 1
  for ($i = 0; $i -lt 12; $i++) {
    try {
      $root = (Read-UI '').SelectSingleNode('/hierarchy/node')
      $xy = @([regex]::Matches([string]$root.bounds, '\d+') | ForEach-Object { [int]$_.Value })
      if ($xy.Count -eq 4 -and (($xy[2] - $xy[0]) -gt ($xy[3] - $xy[1])) -eq $wantWide) {
        Start-Sleep -Milliseconds 500
        return
      }
    } catch {}
    Start-Sleep -Milliseconds 500
  }
  Write-Host "Orientation: UI did not report rotation $angle in time"
}

function Report-UI([xml]$ui) {
  $ui.SelectNodes('//*[@text!="" or @content-desc!=""]') | ForEach-Object {
    $title = ($_.text + $_.'content-desc') -replace '\r?\n', ' | '
    "$title $($_.bounds)"
  }
}

# --- Device display / settings save + restore ----------------------------

function Get-DeviceSettings {
  $size = (A shell wm size) -join "`n"
  $density = (A shell wm density) -join "`n"
  @{
    SizeOverride    = if ($size -match 'Override size:\s*(\d+x\d+)') { $Matches[1] } else { $null }
    DensityOverride = if ($density -match 'Override density:\s*(\d+)') { $Matches[1] } else { $null }
    WindowRotation  = ((A shell wm user-rotation) -join '').Trim()
    AutoRotate      = ((A shell settings get system accelerometer_rotation) -join '').Trim()
    UserRotation    = ((A shell settings get system user_rotation) -join '').Trim()
    Airplane        = ((A shell settings get global airplane_mode_on) -join '').Trim()
  }
}

# Each step runs even if an earlier one fails; returns the list of errors.
function Restore-DeviceSettings($s) {
  $errors = @()
  $steps = @(
    { if ($s.SizeOverride) { A shell wm size $s.SizeOverride } else { A shell wm size reset } },
    { if ($s.DensityOverride) { A shell wm density $s.DensityOverride } else { A shell wm density reset } },
    { if ($s.WindowRotation -match '^lock ([0-3])$') { A shell wm user-rotation lock $Matches[1] } else { A shell wm user-rotation free } },
    { if ($s.UserRotation -match '^[0-3]$') { A shell settings put system user_rotation $s.UserRotation } },
    { if ($s.AutoRotate -match '^[01]$') { A shell settings put system accelerometer_rotation $s.AutoRotate } },
    { if ($s.Airplane -eq '1') { A shell cmd connectivity airplane-mode enable } else { A shell cmd connectivity airplane-mode disable } }
  )
  foreach ($step in $steps) {
    try { & $step | Out-Null } catch { $errors += "settings: $($_.Exception.Message)" }
  }
  return ,$errors
}
