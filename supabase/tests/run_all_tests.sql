-- ==============================================================================
-- Master Test Runner: Local Database Verification Suite
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- ==============================================================================
-- Usage with psql:
--   psql -v ON_ERROR_STOP=1 "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -f supabase/tests/run_all_tests.sql
-- ==============================================================================

-- Enforce fail-fast execution in psql: any unhandled exception immediately halts the script
\set ON_ERROR_STOP on

\echo '======================================================================'
\echo 'Starting The 250 Challenge - Local Database Verification Suite'
\echo '======================================================================'

\echo '\n--> Running 01_auth_and_roles.sql...'
\ir 01_auth_and_roles.sql

\echo '\n--> Running 02_donor_profiles_and_linking.sql...'
\ir 02_donor_profiles_and_linking.sql

\echo '\n--> Running 03_commitments_and_capacity.sql...'
\ir 03_commitments_and_capacity.sql

\echo '\n--> Running 06_payment_claims_and_reversals.sql...'
\ir 06_payment_claims_and_reversals.sql

\echo '\n--> Running 08_rls_isolation.sql...'
\ir 08_rls_isolation.sql

\echo '\n--> Running 11_admin_stats_notifications.sql...'
\ir 11_admin_stats_notifications.sql

\echo '======================================================================'
\echo 'ALL 6 TEST SUITES COMPLETED SUCCESSFULLY'
\echo '======================================================================'
