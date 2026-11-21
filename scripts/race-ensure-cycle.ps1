# Two-session race for ensure_current_cycle() on an UNINITIALIZED cycle (supabase/tests/15b_race_ensure_cycle.sql).
#
# WARNING: this RESETS the LOCAL Supabase database (npx supabase db reset). All local data is deleted.
# That is expected for local dev. It touches only the local docker stack (container below).
#
# Same barrier as scripts/race-last-share.ps1 (advisory lock key 424242, no wall-clock start):
#   - a controller psql session holds pg_advisory_lock(424242) (exclusive)
#   - racers R1 and R2 (role service_role, like pg_cron) block on pg_advisory_lock_shared(424242)
#   - once pg_locks shows 2 waiters, the controller unlocks and both racers call ensure_current_cycle() together
# Expected: exactly one racer creates the cycle, the other gets already_initialized; one cycle row, one set of
# snapshots, one INITIALIZE_CYCLE audit row.
#
# Run from anywhere:  powershell -File scripts/race-ensure-cycle.ps1
# Never prints keys or .env.local values.

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

$container = 'supabase_db_the-250-challenge'
$setupFile = 'supabase/tests/15b_race_ensure_cycle.sql'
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

function Stop-BarrierSessions {
  Invoke-DbScalar "SELECT count(pg_terminate_backend(pid)) FROM pg_locks WHERE locktype = 'advisory' AND objid = $barrierKey AND pid <> pg_backend_pid()" | Out-Null
}

function Send-Controller([string]$line) {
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
  Remove-RacerJobs
  Write-Output 'RESULT: FAIL'
  exit 1
}

Write-Output 'WARNING: resetting the LOCAL Supabase database (all local data will be deleted).'

$running = (docker inspect -f '{{.State.Running}}' $container 2>$null | Out-String).Trim()
if ($running -ne 'true') {
  Write-Output "FAIL: container $container is not running. Start local Supabase first (npx supabase start)."
  exit 1
}

# 1. Reset
$o = npx supabase db reset 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) {
  Write-Output 'FAIL: npx supabase db reset'
  ($o -split "`n") | Select-Object -Last 15
  exit 1
}
Write-Output 'OK: supabase db reset'

# 2. Committed setup: three profiles, current cycle NOT initialized
$o = Get-Content $setupFile | docker exec -i $container psql -U postgres -d postgres -v ON_ERROR_STOP=1 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) {
  Write-Output 'FAIL: race setup (15b_race_ensure_cycle.sql)'
  ($o -split "`n") | Select-Object -Last 15
  exit 1
}
Write-Output 'OK: race setup (3 profiles, 6 shares, current cycle not initialized)'

$cycle = Invoke-DbScalar 'SELECT public.current_cycle_id()'
Write-Output "INFO: current cycle (Asia/Kolkata) = $cycle"

$template = @'
SET ROLE service_role;
BEGIN;
SELECT pg_advisory_lock_shared(424242);
SELECT 'RACE_LOCKED ' || extract(epoch from clock_timestamp())::text;
SELECT public.ensure_current_cycle();
SELECT 'RACE_DONE ' || extract(epoch from clock_timestamp())::text;
COMMIT;
'@

function New-RacerSql {
  return $template.Replace("`r`n", "`n")
}

$jobBlock = {
  param($sql, $container)
  $out = $sql | docker exec -i $container psql -U postgres -d postgres -v ON_ERROR_STOP=1 -At 2>&1 | Out-String
  [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE }
}

try {
  # 3. Arm the barrier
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
  if (-not $armed) { Report $false 'barrier armed'; Stop-Run 'controller never acquired the barrier lock' }
  Write-Output "OK: barrier armed (advisory key $barrierKey held exclusively)"

  # 4. Racers block on the shared lock
  $script:jobs += Start-Job -ScriptBlock $jobBlock -ArgumentList @((New-RacerSql), $container)
  $script:jobs += Start-Job -ScriptBlock $jobBlock -ArgumentList @((New-RacerSql), $container)
  $job1 = $script:jobs[0]
  $job2 = $script:jobs[1]
  Write-Output 'Launched racers R1 and R2; waiting for both to block at the barrier ...'

  $twoWaiting = Wait-Until { (Get-WaiterCount) -eq '2' } 30
  Report $twoWaiting 'both racers were waiting at the barrier (2 waiters seen)'
  if (-not $twoWaiting) { Stop-Run 'did not see 2 waiters at the barrier within 30 s' }

  # 5. Release: both shared waiters are granted together
  Send-Controller "SELECT pg_advisory_unlock($barrierKey);"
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

# 6. Checks
$created1 = ($res1.ExitCode -eq 0) -and ($res1.Output -match '"snapshots_created"')
$created2 = ($res2.ExitCode -eq 0) -and ($res2.Output -match '"snapshots_created"')
$already1 = ($res1.ExitCode -eq 0) -and ($res1.Output -match '"already_initialized": true')
$already2 = ($res2.ExitCode -eq 0) -and ($res2.Output -match '"already_initialized": true')

Report ($created1 -xor $created2) 'exactly one racer created the cycle'
Report (($created1 -and $already2) -or ($created2 -and $already1)) 'the other racer got already_initialized'

$rows = Invoke-DbScalar "SELECT count(*) FROM public.campaign_cycles WHERE id = '$cycle'"
Report ($rows -eq '1') "exactly one campaign_cycles row for $cycle (got $rows)"

$status = Invoke-DbScalar "SELECT initialization_status || ',' || is_active::text FROM public.campaign_cycles WHERE id = '$cycle'"
Report ($status -eq 'INITIALIZED,true') "cycle is INITIALIZED and active (got $status)"

$snaps = Invoke-DbScalar "SELECT count(*) || '/' || COALESCE(sum(committed_shares), 0) FROM public.cycle_commitments WHERE cycle_id = '$cycle'"
Report ($snaps -eq '3/6') "3 snapshots with 6 shares in total, none duplicated (got $snaps)"

$audit = Invoke-DbScalar "SELECT count(*) FROM public.audit_logs WHERE action = 'INITIALIZE_CYCLE' AND target_id = '$cycle'"
Report ($audit -eq '1') "exactly one INITIALIZE_CYCLE audit row (got $audit)"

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
  Write-Output '--- R1 output ---'; $res1.Output
  Write-Output '--- R2 output ---'; $res2.Output
} else {
  Write-Output 'RESULT: PASS'
}
Write-Output 'NOTE: the local DB now holds committed race data and an initialized current cycle.'
Write-Output '      Before running the other suites: npx supabase db reset ; npm run setup:admin'
if ($script:failed) { exit 1 } else { exit 0 }
