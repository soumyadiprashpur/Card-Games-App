# Online QA session helpers. Dot-source per call (state persists in $Out):
#   $Out='app\build\onlineqa-...'; . .\tool\onlineqa\s.ps1
#   OQ-Begin   # backs up match/stats/online files + device settings into $Out
#   ... TapL/TapP/Shot/Labels from tool/deviceqa/v.ps1 ...
#   OQ-End     # restores everything (hash-checked) and device settings
. (Join-Path $PSScriptRoot '..\deviceqa\v.ps1')

function Dump([string]$tag) {
  $u = Read-UI $tag
  Report-UI $u
}

function OQ-Begin {
  $state = Out-Path 'session.clixml'
  if (Test-Path $state) { throw "session already begun ($state)" }
  $settings = Get-DeviceSettings
  A shell am force-stop $pkg
  $b = @((Backup-AppFile 'match.json'), (Backup-AppFile 'stats.json'))
  # Whether files/online existed: OQ-End removes the folder if it did not.
  $onlineDir = $false
  try { $onlineDir = ((A shell run-as $pkg ls files) -join "`n") -match '(^|\s)online(\s|$)' } catch { $onlineDir = $false }
  foreach ($n in 'identity.json', 'active_room.json') {
    $list = ''
    try { $list = (A shell run-as $pkg ls files) -join "`n"; if ($list -match '(^|\s)online(\s|$)') { $list = (A shell run-as $pkg ls files/online) -join "`n" } else { $list = '' } } catch { $list = '' }
    $exists = [bool]($list -split '\s+' | Where-Object { $_ -eq $n })
    $path = Out-Path "backup-online-$n"
    if ($exists) {
      Save-ExecOut $path "run-as $pkg cat files/online/$n" | Out-Null
      $b += @{ Name = "online/$n"; Exists = $true; Path = $path; Hash = (Get-Sha $path) }
    } else {
      $b += @{ Name = "online/$n"; Exists = $false; Path = $path; Hash = $null }
    }
  }
  @{ Settings = $settings; Backups = $b; OnlineDir = $onlineDir } | Export-Clixml $state
  "files/online exists=$onlineDir"
  $b | ForEach-Object { "$($_.Name) exists=$($_.Exists)" }
  $settings
}

function OQ-End {
  $s = Import-Clixml (Out-Path 'session.clixml')
  $errs = @()
  $errs += Restore-DeviceSettings $s.Settings
  A shell am force-stop $pkg
  foreach ($b in $s.Backups) {
    try {
      if ($b.Name -like 'online/*') {
        if ($b.Exists) {
          A push $b.Path $remoteFixture | Out-Null
          A shell run-as $pkg cp $remoteFixture "files/$($b.Name)" | Out-Null
          $chk = Out-Path ("restored-" + ($b.Name -replace '/', '-'))
          Save-ExecOut $chk "run-as $pkg cat files/$($b.Name)" | Out-Null
          if ((Get-Sha $chk) -ne $b.Hash) { throw "hash mismatch $($b.Name)" }
          "Restore: files/$($b.Name) verified"
        } else {
          A shell run-as $pkg rm -f "files/$($b.Name)" | Out-Null
          "Restore: files/$($b.Name) removed"
        }
      } else { Restore-AppFile $b }
    } catch { $errs += $_.Exception.Message }
  }
  # The app created files/online during the session: remove the folder too.
  # (An older session file has no OnlineDir: leave the folder alone.)
  if ($s.ContainsKey('OnlineDir') -and -not $s.OnlineDir) {
    try {
      A shell run-as $pkg rm -rf files/online | Out-Null
      $left = (A shell run-as $pkg ls files) -join "`n"
      if ($left -match '(^|\s)online(\s|$)') { throw 'files/online still there' }
      'Restore: files/online removed (it did not exist before)'
    } catch { $errs += $_.Exception.Message }
  }
  if ($errs.Count) { $errs; throw 'OQ-End had errors' }
  'Session restored'
}

# Polls the UI (<= 45 x ~1.5 s) until it is the human's turn or a panel needs
# a tap. Returns the label lines.
function WaitTurn([int]$max = 45) {
  for ($i = 0; $i -lt $max; $i++) {
    $u = Read-UI ''
    $l = @(Report-UI $u)
    $j = $l -join "`n"
    if ($j -match 'YOUR TURN|Continue|Choose trump|Make .* trump|Match over|won the match|Rejoin|Reconnecting|Play again|I''m back') { return $l }
    Start-Sleep -Milliseconds 700
  }
  $l
}

# Taps the first hand card that the UI marks as playable (falls back to the
# first card). Cards are content-desc '<Rank> of <Suit>' below y=1900.
function PlayCard {
  $u = Read-UI ''
  $cards = @($u.SelectNodes('//*[@content-desc!=""]') | Where-Object { $_.'content-desc' -match ' of (Spades|Hearts|Diamonds|Clubs)' })
  $hand = @($cards | Where-Object { ([regex]::Matches($_.bounds, '\d+') | Select-Object -Index 1).Value -as [int] -gt 1550 })
  $ok = @($hand | Where-Object { $_.enabled -eq 'true' -and $_.'content-desc' -notmatch 'not playable|disabled' })
  $pick = if ($ok.Count) { $ok[0] } else { $hand[0] }
  $xy = @([regex]::Matches($pick.bounds, '\d+') | ForEach-Object { [int]$_.Value })
  "play $($pick.'content-desc' -replace '\n',' | ') of [$(($hand | % { $_.'content-desc' -replace '\n',' ' }) -join '; ')]"
  A shell input tap ([int](($xy[0] + $xy[2]) / 2)) ([int](($xy[1] + $xy[3]) / 2))
}
