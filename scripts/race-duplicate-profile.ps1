# Two-session race for duplicate family-member prevention (supabase/tests/22b_race_duplicate_profile.sql).
#
# One login has the profiles 'Race Holder' and 'Race Other' / 'Cousin'. Racer R1 REGISTERS 'Race Target' / 'Cousin'
# while racer R2 EDITS 'Race Other' into 'Race Target' / 'Cousin'. Each racer keeps its transaction open for about
# 1.5 s after its write (pg_sleep), so neither can commit before the other has run its pre-check: both pre-checks pass
# (an uncommitted row is invisible) and the UNIQUE INDEX uq_donor_profiles_login_person decides. Exactly one must win;
# the other must get the friendly 'already on your login' message (never a raw 'duplicate key' error), and only after
# it waited at the index for the winner to commit.
#
# WARNING: this RESETS the LOCAL Supabase database (npx supabase db reset). All local data is deleted.
# That is expected for local dev. It touches only the local docker stack (container below).
#
# Barrier (advisory lock key 424242) instead of a wall-clock start, as in race-last-share.ps1:
#   - a controller psql session holds pg_advisory_lock(424242) (exclusive)
#   - racers R1 and R2 block on pg_advisory_lock_shared(424242)
#   - once pg_locks shows 2 waiters, the controller unlocks and both racers run at the same instant
#
# Run from anywhere:  powershell -File scripts/race-duplicate-profile.ps1
# Never prints keys or .env.local values (setup:admin output is suppressed).
#
# -SkipReset: do NOT reset the database or run setup:admin; assume the local DB is already clean (it checks that
# nothing is allocated and that the race data is not there). The race itself only needs the database, so this is for a
# local stack whose CLI reset or auth service is not working. The default is the full reset.
#
# -EditDelayMs N: the editing racer waits N ms after the barrier before it calls the function (default 0). With about
# 300 the REGISTER racer writes first and wins, so the LOSER is the edit and the unique_violation handler of
# update_donor_profile_details is the one exercised (with 0 the edit usually wins and register is the loser).

param([switch]$SkipReset, [int]$EditDelayMs = 0)

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

$container = 'supabase_db_the-250-challenge'
$setupFile = 'supabase/tests/22b_race_duplicate_profile.sql'
$loginUid = 'a2200000-0000-4000-8000-000000000001'
$barrierKey = 424242
$script:failed = $false
$script:ctl = $null
$script:jobs = @()

function Report([bool]$ok, [string]$msg) {
  if ($ok) { Write-Output "PASS: $msg" } else { Write-Output "FAIL: $msg"; $script:failed = $true }
}

function Invoke-DbScalar([string]$sql) {
  $o = docker exec -i $container psql -U postgres -d postgres -At -c $sql 2>&1 | Out-String
  return $o.Trim()
}

function Get-WaiterCount {
  return Invoke-DbScalar "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND objid = $barrierKey AND NOT granted"
}

function Get-HolderCount {
  return Invoke-DbScalar "SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND objid = $barrierKey AND granted AND mode = 'ExclusiveLock'"
}

function Wait-Until([scriptblock]$condition, [int]$timeoutSec, [int]$intervalMs = 250) {
  $sw = [System.Diagnostics.Stopwatch]::StartNew()
  while ($sw.Elapsed.TotalSeconds -lt $timeoutSec) {
    if (& $condition) { return $true }
    Start-Sleep -Milliseconds $intervalMs
  }
  return $false
}

# Docker-exec'd psql processes can outlive the host-side client, so end leftover barrier
# sessions (holder and waiters) inside the database.
function Stop-BarrierSessions {
  Invoke-DbScalar "SELECT count(pg_terminate_backend(pid)) FROM pg_locks WHERE locktype = 'advisory' AND objid = $barrierKey AND pid <> pg_backend_pid()" | Out-Null
}

function Send-Controller([string]$line) {
  # Raw ASCII bytes: no encoder, so no BOM in front of the first statement
  $bytes = [System.Text.Encoding]::ASCII.GetBytes($line + "`n")
  $stream = $script:ctl.StandardInput.BaseStream
  $stream.Write($bytes, 0, $bytes.Length)
  $stream.Flush()
}

function Stop-Controller {
  if ($script:ctl -and -not $script:ctl.HasExited) {
    try { $script:ctl.StandardInput.Close() } catch { }
    if (-not $script:ctl.WaitForExit(5000)) { try { $script:ctl.Kill() } catch { } }
  }
}

function Remove-RacerJobs {
  foreach ($j in $script:jobs) { Stop-Job -Job $j -ErrorAction SilentlyContinue; Remove-Job -Job $j -Force -ErrorAction SilentlyContinue }
  $script:jobs = @()
}

function Stop-Run([string]$why) {
  Write-Output "ABORT: $why"
  Stop-BarrierSessions
  Stop-Controller
  if ($script:jobs.Count -gt 0) {
    Wait-Job -Job $script:jobs -Timeout 20 | Out-Null
    foreach ($j in $script:jobs) { Write-Output "--- racer job output ---"; (Receive-Job -Job $j -ErrorAction SilentlyContinue | Out-String).Trim() }
  }
  if ($script:ctl) {
    $e = $script:ctlErr.Result
    if ($e) { Write-Output '--- controller stderr ---'; $e.Trim() }
  }
  Remove-RacerJobs
  Write-Output 'RESULT: FAIL'
  exit 1
}

if (-not $SkipReset) { Write-Output 'WARNING: resetting the LOCAL Supabase database (all local data will be deleted).' } else { Write-Output 'NOTE: -SkipReset: the database is NOT reset; it must already be clean.' }

# 0. Local container must exist and be running
$running = (docker inspect -f '{{.State.Running}}' $container 2>$null | Out-String).Trim()
if ($running -ne 'true') {
  Write-Output "FAIL: container $container is not running. Start local Supabase first (npx supabase start)."
  exit 1
}

if (-not $SkipReset) {
  # 1. Reset
  $o = npx supabase db reset 2>&1 | Out-String
  if ($LASTEXITCODE -ne 0) {
    Write-Output 'FAIL: npx supabase db reset'
    ($o -split "`n") | Select-Object -Last 15
    exit 1
  }
  Write-Output 'OK: supabase db reset'

  # 2. Admin (output suppressed; retry while auth service starts)
  $adminOk = $false
  for ($i = 1; $i -le 10; $i++) {
    $o = npm run setup:admin 2>&1 | Out-String
    if ($LASTEXITCODE -eq 0) { $adminOk = $true; break }
    Start-Sleep -Seconds 3
  }
  if (-not $adminOk) {
    Write-Output 'FAIL: npm run setup:admin'
    ($o -split "`n") | Where-Object { $_ -match 'ERROR|FATAL|Failed|Unexpected' }
    exit 1
  }
  Write-Output 'OK: setup:admin'

} else {
  $clean = Invoke-DbScalar "SELECT public.allocated_shares() || '/' || (SELECT count(*) FROM public.donor_profiles)"
  if ($clean -ne '0/0') {
    Write-Output "FAIL: -SkipReset needs a clean database (allocated shares / profiles = 0/0), got $clean. Reset it first."
    exit 1
  }
  Write-Output 'OK: database is clean (0 shares, 0 profiles), reset skipped'
}

# 3. Committed setup: one login with two profiles
$o = Get-Content $setupFile | docker exec -i $container psql -U postgres -d postgres -v ON_ERROR_STOP=1 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) {
  Write-Output 'FAIL: race setup (22b_race_duplicate_profile.sql)'
  ($o -split "`n") | Select-Object -Last 15
  exit 1
}
Write-Output 'OK: race setup (login A has 2 profiles)'

$otherId = Invoke-DbScalar "SELECT id FROM public.donor_profiles WHERE account_id = '$loginUid' AND full_name = 'Race Other'"
if ($otherId -notmatch '^[0-9a-f-]{36}$') {
  Write-Output "FAIL: could not read the id of 'Race Other' (got: $otherId)"
  exit 1
}

# R1 registers, R2 edits; both then hold their transaction open (pg_sleep) before committing
$template = @'
SET ROLE authenticated;
DO $$ BEGIN
  PERFORM set_config('request.jwt.claim.sub', '{UID}', false);
  PERFORM set_config('request.jwt.claims', '{"sub":"{UID}","role":"authenticated"}', false);
END $$;
BEGIN;
SELECT pg_advisory_lock_shared(424242);
SELECT 'RACE_LOCKED ' || extract(epoch from clock_timestamp())::text;
{PRE}
{CALL}
SELECT pg_sleep(1.5);
SELECT 'RACE_DONE ' || extract(epoch from clock_timestamp())::text;
COMMIT;
'@

function New-RacerSql([string]$call, [int]$delayMs = 0) {
  $pre = if ($delayMs -gt 0) { 'SELECT pg_sleep(' + ($delayMs / 1000.0).ToString([System.Globalization.CultureInfo]::InvariantCulture) + ');' } else { '' }
  return $template.Replace('{UID}', $loginUid).Replace('{PRE}', $pre).Replace('{CALL}', $call).Replace("`r`n", "`n")
}

$callRegister = "SELECT public.register_donor_profile('Race Target', 'Cousin', NULL, 1, true);"
$callEdit = "SELECT public.update_donor_profile_details('$otherId', 'Race Target', 'Cousin');"

$jobBlock = {
  param($sql, $container)
  $out = $sql | docker exec -i $container psql -U postgres -d postgres -v ON_ERROR_STOP=1 -At 2>&1 | Out-String
  [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE; FinishedUtc = [DateTime]::UtcNow }
}

$releasedAt = $null
try {
  # 4. Arm the barrier: one persistent psql session holds the exclusive advisory lock
  $psi = New-Object System.Diagnostics.ProcessStartInfo
  $psi.FileName = 'docker'
  $psi.Arguments = "exec -i $container psql -U postgres -d postgres -At"
  $psi.UseShellExecute = $false
  $psi.CreateNoWindow = $true
  $psi.RedirectStandardInput = $true
  $psi.RedirectStandardOutput = $true
  $psi.RedirectStandardError = $true
  $script:ctl = [System.Diagnostics.Process]::Start($psi)
  $script:ctlOut = $script:ctl.StandardOutput.ReadToEndAsync()
  $script:ctlErr = $script:ctl.StandardError.ReadToEndAsync()

  Send-Controller "SELECT pg_advisory_lock($barrierKey);"
  $armed = Wait-Until { (Get-HolderCount) -eq '1' } 30
  if (-not $armed) { Report $false 'barrier armed (controller holds the exclusive advisory lock)'; Stop-Run 'controller never acquired the barrier lock' }
  Write-Output "OK: barrier armed (advisory key $barrierKey held exclusively)"

  # 5. Racers block on the shared lock
  $script:jobs += Start-Job -ScriptBlock $jobBlock -ArgumentList @((New-RacerSql $callRegister), $container)
  $script:jobs += Start-Job -ScriptBlock $jobBlock -ArgumentList @((New-RacerSql $callEdit $EditDelayMs), $container)
  $job1 = $script:jobs[0]
  $job2 = $script:jobs[1]
  Write-Output 'Launched racers R1 (register) and R2 (edit); waiting for both to block at the barrier ...'

  $twoWaiting = Wait-Until { (Get-WaiterCount) -eq '2' } 30
  Report $twoWaiting 'both racers were waiting at the barrier (2 waiters seen)'
  if (-not $twoWaiting) { Stop-Run 'did not see 2 waiters at the barrier within 30 s' }

  # 6. Release: both shared waiters are granted together
  Send-Controller "SELECT pg_advisory_unlock($barrierKey);"
  $releasedAt = [DateTime]::UtcNow
  $released = Wait-Until { (Get-HolderCount) -eq '0' } 10
  if (-not $released) { Report $false 'barrier released'; Stop-Run 'barrier lock was not released' }
  Stop-Controller

  Wait-Job -Job $job1, $job2 -Timeout 180 | Out-Null
  $res1 = Receive-Job -Job $job1
  $res2 = Receive-Job -Job $job2
}
finally {
  Stop-Controller
  Stop-BarrierSessions
  Remove-RacerJobs
}

# 7. Checks
$ok1 = ($res1.ExitCode -eq 0) -and ($res1.Output -match '"profile_id"')
$ok2 = ($res2.ExitCode -eq 0) -and ($res2.Output -match '"changed": true')
$friendly1 = (-not $ok1) -and ($res1.Output -match 'already on your login')
$friendly2 = (-not $ok2) -and ($res2.Output -match 'already on your login')
$raw1 = $res1.Output -match 'duplicate key|violates unique'
$raw2 = $res2.Output -match 'duplicate key|violates unique'

Report ($ok1 -xor $ok2) 'exactly one racer won (R1 register xor R2 edit)'
Report (($ok1 -and $friendly2) -or ($ok2 -and $friendly1)) "the other racer got the friendly 'already on your login' message"
Report (-not ($raw1 -or $raw2)) "no racer saw a raw 'duplicate key' database error"

$keyCount = Invoke-DbScalar "SELECT count(*) FROM public.donor_profiles WHERE account_id = '$loginUid' AND public.normalize_person_text(full_name) = 'race target' AND public.normalize_person_text(care_of) = 'cousin'"
Report ($keyCount -eq '1') "exactly one profile ended with the target name and C/o (got $keyCount)"

$total = Invoke-DbScalar "SELECT count(*) FROM public.donor_profiles WHERE account_id = '$loginUid'"
$expectedTotal = if ($ok1) { '3' } else { '2' }
Report ($total -eq $expectedTotal) "the login has $expectedTotal profiles (R1 adds one, R2 renames one) (got $total)"

# The loser must have WAITED at the index for the winner's commit (the winner holds its transaction ~1.5 s). If it
# finished almost at once, the pre-check caught it and the index path was not exercised.
$loserRes = if ($ok1 -and -not $ok2) { $res2 } elseif ($ok2 -and -not $ok1) { $res1 } else { $null }
if ($loserRes -and $releasedAt) {
  $waitedMs = ($loserRes.FinishedUtc - $releasedAt).TotalMilliseconds
  Report ($waitedMs -ge 1000) ("the loser waited {0:N0} ms at the unique index before the friendly error (index path exercised)" -f $waitedMs)
} else {
  Report $false 'could not identify a single loser to time'
}

# Gap between the two racers leaving the barrier (both timestamps come from the DB clock)
$m1 = [regex]::Match($res1.Output, 'RACE_LOCKED ([0-9.]+)')
$m2 = [regex]::Match($res2.Output, 'RACE_LOCKED ([0-9.]+)')
if ($m1.Success -and $m2.Success) {
  $gapMs = [math]::Abs(([double]$m1.Groups[1].Value) - ([double]$m2.Groups[1].Value)) * 1000
  if ($gapMs -lt 50) {
    Write-Output ("INFO: PASS - racers left the barrier {0:N1} ms apart (limit 50 ms)" -f $gapMs)
  } else {
    Write-Output ("INFO: WARN - racers left the barrier {0:N1} ms apart (limit 50 ms)" -f $gapMs)
  }
} else {
  Write-Output 'INFO: WARN - could not read the barrier-exit timestamps from the racers'
}

if ($script:failed) {
  Write-Output 'RESULT: FAIL'
  Write-Output '--- R1 (register) output ---'; $res1.Output
  Write-Output '--- R2 (edit) output ---'; $res2.Output
} else {
  Write-Output 'RESULT: PASS'
}
Write-Output 'NOTE: the local DB now holds committed race data.'
Write-Output '      Before running the other suites: npx supabase db reset ; npm run setup:admin'
if ($script:failed) { exit 1 } else { exit 0 }
