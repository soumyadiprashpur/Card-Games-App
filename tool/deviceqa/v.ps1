# Interactive helpers for manual emulator sessions. Dot-source it:
#   $Serial='emulator-5554'; $Out='app\build\deviceqa-out\manual'   # optional
#   . .\tool\deviceqa\v.ps1
#   Begin-Session                  # back up match.json/stats.json + settings
#   Fixture qa-matchpoint; Labels; TapL 'Continue'; Shot 'after-continue'
#   End-Session                    # restore (hash-checked) + reset settings
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'device-helpers.ps1')
function Shot([string]$n) { Start-Sleep -Milliseconds 400; Snapshot "shot-$n"; "saved $(Out-Path "shot-$n.png")" }
function Portrait { Orientation 0 }
function Landscape { Orientation 1 }
function Small([string]$o) { if ($o -eq 'p') { A shell wm size 945x1680 } else { A shell wm size 882x1943 }; Start-Sleep -Milliseconds 1200 }
function Full { A shell wm size reset; Start-Sleep -Milliseconds 1000 }
function Labels { Report-UI (Read-UI '') }
function Fixture([string]$name) { Load-Fixture $name; "loaded $name" }
function TapL([string]$l) { $u = Read-UI ''; Tap-Label $u $l }
function TapP([string]$p) {
  $u = Read-UI ''
  $n = $u.SelectNodes('//*[@text!="" or @content-desc!=""]') | Where-Object { $_.text -like $p -or $_.'content-desc' -like $p } | Select-Object -First 1
  if (!$n) { throw "no $p" }
  $xy = @([regex]::Matches($n.bounds, '\d+') | ForEach-Object { [int]$_.Value })
  A shell input tap ([int](($xy[0] + $xy[2]) / 2)) ([int](($xy[1] + $xy[3]) / 2)); "tapped $p"
}
function Begin-Session {
  $script:DQSettings = Get-DeviceSettings
  A shell am force-stop $pkg
  $script:DQBackups = @((Backup-AppFile 'match.json'), (Backup-AppFile 'stats.json'))
  "Session backups in $DQOut"
}
function End-Session {
  $errs = @()
  if ($script:DQSettings) { $errs += Restore-DeviceSettings $script:DQSettings }
  A shell am force-stop $pkg
  foreach ($b in $script:DQBackups) { try { Restore-AppFile $b } catch { $errs += $_.Exception.Message } }
  Open-App
  if ($errs.Count) { $errs; throw "End-Session had errors; backups stay in $DQOut" }
  'Session restored'
}
