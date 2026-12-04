# Bot-pacing probe: makes one human move (Continue/Pass/No double/No redouble,
# or the first playable hand card), then polls match.json (<=60 times) and
# prints each saved state change with a host timestamp in ms. Expects a
# full-size portrait screen (hand cards below y=1550 px). No backup/restore:
# load a fixture first (v.ps1 Begin-Session / Fixture) and restore afterwards.
#   powershell -ExecutionPolicy Bypass -File tool/deviceqa/measure.ps1 [-Serial ...] [-Out ...]
param([string]$Serial = 'emulator-5554', [string]$Out)
. (Join-Path $PSScriptRoot 'v.ps1')
$ErrorActionPreference = 'Continue'
function Probe { ((A exec-out run-as $pkg grep -o 'stateVersion.:[0-9]*,.phase.:.[a-zA-Z]*.,.turn.:[0-9a-z]*' files/match.json) -join '') -replace '[^a-zA-Z0-9:,]', '' }
function Tap-Node($n) { $xy = @([regex]::Matches($n.bounds, '\d+') | ForEach-Object { [int]$_.Value }); A shell input tap ([int](($xy[0] + $xy[2]) / 2)) ([int](($xy[1] + $xy[3]) / 2)) }
$last = Probe; $log = @()
$labels = @('Continue', 'Pass', 'No double', 'No redouble')
$u0 = Read-UI ''
$hit = $u0.SelectNodes('//*[@content-desc!="" or @text!=""]') | Where-Object { $_.text -in $labels -or $_.'content-desc' -in $labels } | Select-Object -First 1
if ($hit) {
  Tap-Node $hit; "tapped $($hit.text)$($hit.'content-desc')"
  for ($j = 0; $j -lt 10; $j++) { $p = Probe; if ($p -ne $last) { $last = $p; break }; Start-Sleep -Milliseconds 100 }
} elseif ($last -match 'turn:0$') {
  $cards = @($u0.SelectNodes('//*[@content-desc!=""]') | Where-Object { ((([string]$_.'content-desc') -split "`n")[0] -match '^(Ace|King|Queen|Jack|10|9|8|7) of ') -and ([regex]::Matches($_.bounds, '\d+')[1].Value -as [int]) -gt 1550 })
  foreach ($cd in $cards) {
    Tap-Node $cd; $p = Probe
    if ($p -eq $last) { Start-Sleep -Milliseconds 250; $p = Probe }
    if ($p -ne $last) { $last = $p; break }
  }
}
$sw = [Diagnostics.Stopwatch]::StartNew(); $log += "0 $last"
for ($i = 0; $i -lt 60; $i++) {
  $p = Probe
  if ($p -ne $last) { $log += "$($sw.ElapsedMilliseconds) $p"; $last = $p; if ($p -match 'turn:0$') { break } }
  Start-Sleep -Milliseconds 60
}
$log
