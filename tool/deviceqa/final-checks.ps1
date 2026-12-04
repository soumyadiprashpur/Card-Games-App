# Emulator acceptance checks for the "29" app. See README.md in this folder.
#   powershell -ExecutionPolicy Bypass -File tool/deviceqa/final-checks.ps1 [-Out <dir>] [-Serial <id>]
# Backs up the device's match.json / stats.json first and restores them at
# the end (SHA-256 verified); restores display size/density, rotation and
# airplane mode even when a check or the script fails.
param(
  [string]$Out,
  [string]$Serial = 'emulator-5554',
  [string[]]$Only   # optional: run only these check names
)
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'device-helpers.ps1')

Start-Transcript -LiteralPath (Out-Path 'run.log') | Out-Null
"Device $DQSerial, adb $adb"
"Output folder: $DQOut"

$summary = [System.Collections.Generic.List[string]]::new()
$NBSP = [char]0xA0   # the app writes "trick<NBSP>N" so the number never wraps alone

function Check([string]$name, [scriptblock]$body) {
  if ($Only -and ($Only -notcontains $name)) { return }
  "### $name"
  try { & $body; $summary.Add("PASS $name") }
  catch {
    $summary.Add("FAIL $name - $($_.Exception.Message)")
    "FAIL: $($_.Exception.Message)"
    try { Snapshot "failure-$name" } catch {}
  }
}
function Find-Ui([xml]$ui, [string]$pattern) {
  $ui.SelectNodes('//*[@text!="" or @content-desc!=""]') |
    Where-Object { $_.text -like $pattern -or $_.'content-desc' -like $pattern }
}
function Visible([xml]$ui, [string[]]$labels) {
  foreach ($label in $labels) {
    if (!(Find-Ui $ui "*$label*")) { throw "Missing visible text: $label" }
    "Visible: $label"
  }
}
function Wait-State([scriptblock]$ready, [int]$ms = 10000) {
  $watch = [System.Diagnostics.Stopwatch]::StartNew()
  do {
    $current = Current-State
    if (& $ready $current) { return $current }
    Start-Sleep -Milliseconds 150
  } while ($watch.ElapsedMilliseconds -lt $ms)
  throw "State did not advance within $ms ms (v$($current.state.stateVersion) $($current.state.phase) turn $($current.state.turn))"
}
function Wait-Ui([string]$pattern, [int]$ms = 12000) {
  $watch = [System.Diagnostics.Stopwatch]::StartNew()
  do {
    $ui = Read-UI ''
    if (Find-Ui $ui $pattern) { return $watch.ElapsedMilliseconds }
    Start-Sleep -Milliseconds 300
  } while ($watch.ElapsedMilliseconds -lt $ms)
  throw "UI never showed '$pattern' within $ms ms"
}
function Capture([string]$shot) {
  $ui = Read-UI $shot
  Snapshot $shot
  return $ui
}
function Scenario([string]$fixture, [string]$shot) {
  Load-Fixture $fixture
  Start-Sleep -Seconds 11
  return Capture $shot
}
function Tap-Pattern([xml]$ui, [string]$pattern) {
  $node = Find-Ui $ui $pattern | Select-Object -First 1
  if (!$node) { throw "No UI match for $pattern" }
  $xy = @([regex]::Matches($node.bounds, '\d+') | ForEach-Object { [int]$_.Value })
  $x = [int](($xy[0] + $xy[2]) / 2); $y = [int](($xy[1] + $xy[3]) / 2)
  "Tap $pattern at $x,$y"
  A shell input tap $x $y
}
function Width([xml]$ui, [string]$prefix) {
  $node = Find-Ui $ui "$prefix*" | Select-Object -First 1
  if (!$node) { throw "No card $prefix" }
  $xy = @([regex]::Matches($node.bounds, '\d+') | ForEach-Object { [int]$_.Value })
  $density = ([regex]::Match((A shell wm density | Out-String), '(\d+)\s*$').Groups[1].Value -as [double]) / 160
  "Measured $prefix about $([math]::Round(($xy[2] - $xy[0]) / $density)) dp wide"
}

# 1. Save the player's data and the device settings before touching anything.
$exitCode = 0
$backups = @()
$settings = $null
try {
  A get-state | Out-Null
  $settings = Get-DeviceSettings
  "Saved settings: " + (($settings.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join ', ')
  A shell am force-stop $pkg
  $backups = @((Backup-AppFile 'match.json'), (Backup-AppFile 'stats.json'))
} catch {
  "ABORT before any change: $($_.Exception.Message)"
  Stop-Transcript | Out-Null
  exit 2
}

try {
  Orientation 0
  Check 'private-and-layout' {
    $u = Scenario 'qa-private-spades' 'final-private-portrait'
    Visible $u @('Spades', 'Only you know', 'YOUR TURN', 'Last trick', 'Skip', 'Follow')
    if ((Find-Ui $u '*Revealed to everyone*') -or (Find-Ui $u '*Revealed to all*')) { throw 'Private trump labelled public' }
    Width $u 'Ace of Spades, trump'; Width $u 'King of Hearts'
    Orientation 1
    $u = Capture 'final-private-landscape'
    Visible $u @('Spades', 'Only you know', 'YOUR TURN', 'Last trick', 'Skip')
    Width $u 'Ace of Spades, trump'; Width $u 'King of Hearts'
    try {
      A shell wm size 945x1680          # 360x640 dp at the emulator's density
      Start-Sleep -Milliseconds 800
      $u = Capture 'final-small-landscape-640x360'
      Visible $u @('Spades', 'Only you know', 'YOUR TURN', 'Last trick', 'Skip')
      Width $u 'Ace of Spades, trump'
      A shell wm size 882x1943          # 740x336 dp in landscape
      Start-Sleep -Milliseconds 800
      $u = Capture 'final-small-landscape-740x336'
      Visible $u @('Spades', 'Only you know', 'YOUR TURN', 'Last trick', 'Skip')
      Orientation 0
      A shell wm size 945x1680
      Start-Sleep -Milliseconds 800
      $u = Capture 'final-small-portrait-360x640'
      Visible $u @('Spades', 'Only you know', 'YOUR TURN', 'Last trick', 'Skip')
      Width $u 'Ace of Spades, trump'
    } finally { A shell wm size reset }
  }
  Check 'picker-and-commit' {
    Orientation 0
    $u = Scenario 'qa-picker' 'final-picker-portrait'
    Visible $u @('Choose trump', '7th card', 'Joker', 'Spades', 'Hearts', 'Diamonds', 'Clubs')
    Orientation 1
    $u = Capture 'final-picker-landscape'
    Visible $u @('Choose trump', '7th card', 'Joker', 'Spades', 'Hearts', 'Diamonds', 'Clubs')
    Tap-Label $u 'Hearts'
    $u = Read-UI 'final-picker-hearts-selected'
    Tap-Pattern $u 'Make*Hearts*trump*'
    $r = Wait-State { param($m) $m.state.trumpChoice -eq 'hearts' }
    "Saved trump choice: $($r.state.trumpChoice), v$($r.state.stateVersion)"
  }
  Check 'hidden-and-human-reveal' {
    Orientation 0
    $u = Scenario 'qa-public-hearts' 'final-hidden-hearts'
    Visible $u @('Trump: hidden', 'Trump, hidden', 'Reveal trump', 'Last trick', 'Skip')
    if (Find-Ui $u '*Only you know*') { throw 'Non-bidder received private caption' }
    Tap-Label $u 'Reveal trump'
    $u = Capture 'final-reveal-confirm'
    Visible $u @('Reveal trump?', 'Everyone will see it', 'Reveal')
    Tap-Label $u 'Reveal'
    Start-Sleep -Milliseconds 490
    Snapshot 'final-human-reveal-banner'
    $u = Capture 'final-public-hearts'
    Visible $u @('Hearts', 'Revealed to all', 'by you', "trick${NBSP}1", 'play a Hearts card')
    $r = Current-State
    if (!$r.state.trumpRevealed -or !$r.state.mustPlayTrump) { throw 'Reveal or must-play failed to save' }
    Orientation 1
    $u = Capture 'final-public-hearts-landscape'
    Visible $u @('Hearts', 'Revealed to all', 'play a Hearts card')
  }
  Check 'hard-isolate-offline-and-resume' {
    A shell cmd connectivity airplane-mode enable
    if ((A shell settings get global airplane_mode_on).Trim() -ne '1') { throw 'Airplane mode did not enable' }
    Orientation 0
    $u = Scenario 'qa-hard-opening' 'final-hard-opening'
    Visible $u @('Hard bots', 'YOUR TURN', 'Bid 16', 'Pass')
    $timer = [System.Diagnostics.Stopwatch]::StartNew()
    Tap-Label $u 'Bid 16'
    $r = Wait-State { param($m) $m.state.stateVersion -ge 2 } 6500
    "First background bot move saved by $($timer.ElapsedMilliseconds) ms incl. default pause and ADB polling"
    $r = Wait-State { param($m) $m.state.turn -eq 0 -or $m.state.phase -eq 'matchEnd' } 10000
    $version = $r.state.stateVersion
    "Hard progressed to v$version, $($r.state.phase), turn $($r.state.turn)"
    A shell am force-stop $pkg; Open-App; Start-Sleep -Seconds 11
    $u = Capture 'final-hard-offline-resume'
    Visible $u @('Hard bots', 'Hand 1')
    $r = Current-State
    if ($r.state.stateVersion -ne $version) { throw 'Position changed after offline restart' }
    "Airplane-mode restart resumed v$version"
  }
  Check 'bot-reveal-timing' {
    Orientation 0
    A shell am force-stop $pkg
    Restore (Join-Path $DQFixtures 'qa-bot-reveal.json') 'match.json'
    $remoteVideo = '/sdcard/cardgame-qa-bot-reveal.mp4'
    $recorder = Start-Process -FilePath $adb -ArgumentList @(
      '-s', $DQSerial, 'shell', 'screenrecord', '--size', '720x1600',
      '--bit-rate', '2000000', '--time-limit', '21', $remoteVideo
    ) -WindowStyle Hidden -PassThru
    Start-Sleep -Milliseconds 600
    Open-App
    if (!$recorder.WaitForExit(27000)) { throw 'ADB screenrecord timed out' }
    if ($recorder.ExitCode -ne 0) { throw "ADB screenrecord failed: $($recorder.ExitCode)" }
    A pull $remoteVideo (Out-Path 'final-bot-reveal.mp4')
    A shell rm $remoteVideo
    $u = Capture 'final-bot-reveal'
    Visible $u @('Spades', 'Revealed to all', 'by West', "trick${NBSP}6")
    $r = Current-State
    if (!$r.state.trumpRevealed -or $r.state.revealedBy -ne 3 -or $r.state.revealTrick -ne 6) {
      throw 'Bot reveal metadata not persisted'
    }
  }
  Check 'joker-reveal' {
    Orientation 0
    $u = Scenario 'qa-joker' 'final-joker-hidden'
    Visible $u @('Trump: hidden', 'Tap to reveal')
    Tap-Pattern $u '*Trump, hidden*'
    $u = Read-UI 'final-joker-confirm'
    Tap-Label $u 'Reveal'
    Start-Sleep -Milliseconds 500
    Snapshot 'final-joker-banner'
    $u = Capture 'final-joker-revealed'
    Visible $u @('No trump', 'Joker')
    $r = Current-State
    if (!$r.state.trumpRevealed -or $r.state.trumpChoice -ne 'joker' -or $null -ne $r.state.trumpSuit) {
      throw 'Incorrect persisted Joker reveal'
    }
  }
  Check 'forced-seventh-trick-8' {
    Orientation 0
    $u = Scenario 'qa-forced-seventh' 'final-seventh-private'
    Visible $u @('Only you know', 'Play 7th card')
    Tap-Pattern $u '*TRUMP*Only you know*'
    Start-Sleep -Milliseconds 270
    Snapshot 'final-seventh-collecting'
    $r = Wait-State { param($m) $m.state.handNumber -gt 1 }
    $h = $r.state.lastHandResult
    if (!$h.trumpRevealed -or $h.revealedBy -ne 0 -or $h.trumpSuit -ne 'S') { throw 'Forced reveal missing in result' }
    # The hand is saved before the trick-collect animation ends; wait for the
    # result panel's Continue button instead of a fixed sleep.
    $ms = Wait-Ui 'Continue' 12000
    "Continue UI after $ms ms post-save"
    $u = Capture 'final-seventh-hand-result'
    Visible $u @('Hand 1', 'Continue', 'Spades')
    if (Find-Ui $u '*YOUR TURN*') { throw 'Next hand leaked behind result' }
  }
  Check 'last-trick-and-skip' {
    Orientation 1
    $u = Scenario 'qa-skip' 'final-last-and-skip'
    Visible $u @('Last trick', 'Skip')
    Tap-Label $u 'Last trick'
    $u = Capture 'final-last-trick-dialog'
    Report-UI $u
    A shell input keyevent 4
    $u = Read-UI 'final-before-skip'
    Tap-Label $u 'Skip'
    $r = Wait-State { param($m) $m.state.handNumber -gt 1 } 18000
    $u = Capture 'final-skip-hand-result'
    Visible $u @('Hand 1', 'Continue')
    if ($r.state.lastHandResult.handNumber -ne 1) { throw 'Skip failed to score the original hand' }
  }
  Check 'hold-and-difficulty-picker' {
    Orientation 0
    $u = Scenario 'qa-hold-duel' 'final-hold-duel'
    Visible $u @('YOUR TURN', 'Hold 17', 'Pass')
    Tap-Label $u 'Home'
    $u = Read-UI 'final-home'
    Tap-Label $u 'New match vs bots'
    $u = Read-UI 'final-new-match-confirm'
    if (Find-Ui $u '*Start a new match?*') { Tap-Label $u 'New match'; $u = Capture 'final-difficulty-picker' }
    Visible $u @('Choose bot difficulty', 'Easy', 'Hard')
    if (Find-Ui $u '*Medium*') { throw 'Retired Medium appears in picker' }
  }
} catch {
  $summary.Add("FAIL script - $($_.Exception.Message)")
  "Script error: $($_.Exception.Message)"
} finally {
  # 2. Always put the device back the way it was.
  "### restore"
  $restoreErrors = @()
  $restoreErrors += Restore-DeviceSettings $settings
  try { A shell am force-stop $pkg } catch { $restoreErrors += "force-stop: $($_.Exception.Message)" }
  foreach ($b in $backups) {
    try { Restore-AppFile $b } catch { $restoreErrors += "data: $($_.Exception.Message)" }
  }
  try { A shell rm -f $remoteFixture $remoteXml | Out-Null } catch {}
  try { Open-App } catch {}
  if ($restoreErrors.Count) {
    foreach ($e in $restoreErrors) { $summary.Add("FAIL restore - $e") }
    "WARNING: backups are kept in $DQOut (backup-match.json / backup-stats.json)"
  } else { $summary.Add('PASS restore (data hash-verified, settings reset)') }
  Set-Content -LiteralPath (Out-Path 'summary.txt') -Value $summary -Encoding utf8
  ''
  $summary
  "Output: $DQOut"
  if ($summary | Where-Object { $_ -like 'FAIL*' }) { $exitCode = 1 }
  Stop-Transcript | Out-Null
}
exit $exitCode
