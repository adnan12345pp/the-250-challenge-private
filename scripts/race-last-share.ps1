# Two-session race for the last 10 shares (supabase/tests/09b_race_last_share.sql).
#
# WARNING: this RESETS the LOCAL Supabase database (npx supabase db reset). All local data is deleted.
# That is expected for local dev. It touches only the local docker stack (container below).
#
# Run from anywhere:  powershell -File scripts/race-last-share.ps1
# Never prints keys or .env.local values (setup:admin output is suppressed).

$ErrorActionPreference = 'Continue'
Set-Location (Split-Path $PSScriptRoot -Parent)

$container = 'supabase_db_the-250-challenge'
$setupFile = 'supabase/tests/09b_race_last_share.sql'
$r1 = 'a0000000-0000-4000-8000-000000000002'
$r2 = 'a0000000-0000-4000-8000-000000000003'
$script:failed = $false

function Report([bool]$ok, [string]$msg) {
  if ($ok) { Write-Output "PASS: $msg" } else { Write-Output "FAIL: $msg"; $script:failed = $true }
}

function Invoke-DbScalar([string]$sql) {
  $o = docker exec -i $container psql -U postgres -d postgres -At -c $sql 2>&1 | Out-String
  return $o.Trim()
}

Write-Output 'WARNING: resetting the LOCAL Supabase database (all local data will be deleted).'

# 0. Local container must exist and be running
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

# 3. Committed setup: X holds 3990 shares
$o = Get-Content $setupFile | docker exec -i $container psql -U postgres -d postgres -v ON_ERROR_STOP=1 2>&1 | Out-String
if ($LASTEXITCODE -ne 0) {
  Write-Output 'FAIL: race setup (09b_race_last_share.sql)'
  ($o -split "`n") | Select-Object -Last 15
  exit 1
}
Write-Output 'OK: race setup (3990 of 4000 shares allocated)'

# 4. Both racers wait until the same DB-clock instant, then register 10 shares each
$t0 = Invoke-DbScalar "SELECT (clock_timestamp() + interval '10 seconds')::text"

$template = @'
BEGIN;
DO $$ BEGIN
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', '{UID}', true);
  PERFORM set_config('request.jwt.claims', '{"sub":"{UID}","role":"authenticated"}', true);
END $$;
SELECT pg_sleep_until('{T0}'::timestamptz);
SELECT 'RACE_START ' || extract(epoch from clock_timestamp())::text;
SELECT public.register_donor_profile('{NAME}', NULL, NULL, 10, true);
COMMIT;
'@

function New-RacerSql([string]$uid, [string]$name) {
  return $template.Replace('{UID}', $uid).Replace('{T0}', $t0).Replace('{NAME}', $name).Replace("`r`n", "`n")
}

$jobBlock = {
  param($sql, $container)
  $out = $sql | docker exec -i $container psql -U postgres -d postgres -v ON_ERROR_STOP=1 -At 2>&1 | Out-String
  [pscustomobject]@{ Output = $out; ExitCode = $LASTEXITCODE }
}

Write-Output "Launching two sessions (R1, R2); both start at DB time $t0 ..."
$j1 = Start-Job -ScriptBlock $jobBlock -ArgumentList @((New-RacerSql $r1 'Racer R1'), $container)
$j2 = Start-Job -ScriptBlock $jobBlock -ArgumentList @((New-RacerSql $r2 'Racer R2'), $container)
Wait-Job -Job $j1, $j2 -Timeout 180 | Out-Null
$res1 = Receive-Job -Job $j1
$res2 = Receive-Job -Job $j2
Remove-Job -Job $j1, $j2 -Force

# 5. Checks
$ok1 = ($res1.ExitCode -eq 0) -and ($res1.Output -match '"success": true')
$ok2 = ($res2.ExitCode -eq 0) -and ($res2.Output -match '"success": true')
$lose1 = (-not $ok1) -and ($res1.Output -match 'Not enough shares available')
$lose2 = (-not $ok2) -and ($res2.Output -match 'Not enough shares available')

Report ($ok1 -xor $ok2) 'exactly one racer succeeded'
Report (($ok1 -and $lose2) -or ($ok2 -and $lose1)) "the other racer failed with 'Not enough shares available'"

$alloc = Invoke-DbScalar 'SELECT public.allocated_shares()'
Report ($alloc -eq '4000') "allocated_shares() = 4000 exactly (got $alloc)"

$loserUid = $null
if ($ok1 -and -not $ok2) { $loserUid = $r2 } elseif ($ok2 -and -not $ok1) { $loserUid = $r1 }
if ($loserUid) {
  $cnt = Invoke-DbScalar "SELECT count(*) FROM public.donor_profiles WHERE account_id = '$loserUid'"
  Report ($cnt -eq '0') "losing user has no donor_profiles row (count $cnt)"
} else {
  Report $false 'losing user has no donor_profiles row (could not identify a single loser)'
}

# Informational: did both sessions reach the register call at about the same time?
$m1 = [regex]::Match($res1.Output, 'RACE_START ([0-9.]+)')
$m2 = [regex]::Match($res2.Output, 'RACE_START ([0-9.]+)')
if ($m1.Success -and $m2.Success) {
  $deltaMs = [math]::Abs(([double]$m1.Groups[1].Value) - ([double]$m2.Groups[1].Value)) * 1000
  if ($deltaMs -le 1000) {
    Write-Output ("INFO: both sessions reached register_donor_profile {0:N0} ms apart (real overlap)" -f $deltaMs)
  } else {
    Write-Output ("WARN: sessions started {0:N0} ms apart; contention on the lock was weak" -f $deltaMs)
  }
} else {
  Write-Output 'WARN: could not read start times from the sessions'
}

if ($script:failed) {
  Write-Output 'RESULT: FAIL'
  Write-Output '--- R1 output ---'; $res1.Output
  Write-Output '--- R2 output ---'; $res2.Output
} else {
  Write-Output 'RESULT: PASS'
}
Write-Output 'NOTE: the local DB now holds committed race data (4000 shares allocated).'
Write-Output '      Before running the other suites: npx supabase db reset ; npm run setup:admin'
if ($script:failed) { exit 1 } else { exit 0 }
