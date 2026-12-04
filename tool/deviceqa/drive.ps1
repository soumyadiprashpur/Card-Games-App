# Plays the current match forward from the device (auction: Bid 16 or Pass,
# trump: Hearts, doubles: No, play: first legal card) until a Continue/Play
# again screen or -Iters loops. Expects a full-size portrait screen: hand
# cards are found below y=1550 px. Does NOT back up or restore data: load a
# fixture first (v.ps1 Begin-Session / Fixture) and restore afterwards.
#   powershell -ExecutionPolicy Bypass -File tool/deviceqa/drive.ps1 [-Iters 60] [-Serial ...] [-Out ...]
param([int]$Iters = 60, [string]$Serial = 'emulator-5554', [string]$Out)
. (Join-Path $PSScriptRoot 'v.ps1')
$ErrorActionPreference = 'Continue'
$cardRx = '^(Ace|King|Queen|Jack|10|9|8|7) of (Spades|Hearts|Diamonds|Clubs)'
for ($i = 0; $i -lt $Iters; $i++) {
  try { $m = Current-State } catch { Start-Sleep -Milliseconds 300; continue }
  $s = $m.state
  $u = Read-UI ''
  $nodes = @($u.SelectNodes('//*[@text!="" or @content-desc!=""]'))
  $lab = { param($p) $nodes | Where-Object { ($_.text -like $p) -or ((([string]$_.'content-desc') -split "`n")[0] -like $p) } | Select-Object -First 1 }
  $tap = { param($n) $xy = @([regex]::Matches($n.bounds, '\d+') | ForEach-Object { [int]$_.Value }); A shell input tap ([int](($xy[0] + $xy[2]) / 2)) ([int](($xy[1] + $xy[3]) / 2)) }
  $c = & $lab 'Continue'; if ($c) { "[$i] Continue (hand $($s.handNumber))"; & $tap $c; Start-Sleep 1; continue }
  $pa = & $lab 'Play again'; if ($pa) { "[$i] MATCH END"; break }
  if ($s.turn -ne 0) { Start-Sleep -Milliseconds 400; continue }
  $v = $s.stateVersion
  switch ($s.phase) {
    'auction' { $b = & $lab 'Bid 16'; if (!$b) { $b = & $lab 'Pass' }; "[$i] auction tap $($b.text)$(([string]$b.'content-desc'))"; & $tap $b }
    'trumpSelect' {
      $h = & $lab 'Hearts'; & $tap $h; Start-Sleep -Milliseconds 600
      $u = Read-UI ''
      $mk = $u.SelectNodes('//*[@content-desc!="" or @text!=""]') | Where-Object { $_.'content-desc' -like 'Make*' -or $_.text -like 'Make*' } | Select-Object -First 1
      "[$i] trump Hearts"; & $tap $mk
    }
    { $_ -like 'double*' } { $n = & $lab 'No double'; if (!$n) { $n = & $lab 'No redouble' }; "[$i] $($s.phase) no"; if ($n) { & $tap $n } }
    'play' {
      $cards = @($nodes | Where-Object { (([string]$_.'content-desc') -split "`n")[0] -match $cardRx -and ([regex]::Matches($_.bounds, '\d+')[1].Value -as [int]) -gt 1550 })
      foreach ($cd in $cards) {
        & $tap $cd; Start-Sleep -Milliseconds 700
        $n2 = (Current-State).state.stateVersion
        if ($n2 -ne $v) { "[$i] played $((([string]$cd.'content-desc') -split "`n")[0])"; break }
      }
    }
    default { "[$i] phase $($s.phase)"; Start-Sleep -Milliseconds 400 }
  }
  Start-Sleep -Milliseconds 300
}
$s = (Current-State).state; "END hand $($s.handNumber) phase $($s.phase) v$($s.stateVersion) scores $($s.scores -join ',')"
