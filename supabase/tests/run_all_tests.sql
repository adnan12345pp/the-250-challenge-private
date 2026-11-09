-- ==============================================================================
-- Master Test Runner: Stage 2 Local Database Verification Suite
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- ==============================================================================
-- Usage with psql:
--   psql -v ON_ERROR_STOP=1 "postgresql://postgres:postgres@127.0.0.1:54322/postgres" -f supabase/tests/run_all_tests.sql
-- Or via npm:
--   npm run test:db
-- ==============================================================================

-- Enforce fail-fast execution in psql: any unhandled exception immediately halts the script
\set ON_ERROR_STOP on

\echo '======================================================================'
\echo 'Starting The 250 Challenge - Stage 2 Local Database Verification Suite'
\echo '======================================================================'

\echo '\n--> Running 01_auth_and_roles.sql...'
\ir 01_auth_and_roles.sql

\echo '\n--> Running 02_donor_profiles_and_linking.sql...'
\ir 02_donor_profiles_and_linking.sql

\echo '\n--> Running 03_commitments_and_capacity.sql...'
\ir 03_commitments_and_capacity.sql

\echo '\n--> Running 04_waitlist_and_lifecycle.sql...'
\ir 04_waitlist_and_lifecycle.sql

\echo '\n--> Running 05_cycle_initialization_snapshots.sql...'
\ir 05_cycle_initialization_snapshots.sql

\echo '\n--> Running 06_payment_claims_and_reversals.sql...'
\ir 06_payment_claims_and_reversals.sql

\echo '\n--> Running 07_guest_donations.sql...'
\ir 07_guest_donations.sql

\echo '\n--> Running 08_rls_isolation.sql...'
\ir 08_rls_isolation.sql

\echo '\n--> Running 09_concurrency_and_mutex.sql...'
\ir 09_concurrency_and_mutex.sql

\echo '\n--> Running 10_edge_cases_and_nulls.sql...'
\ir 10_edge_cases_and_nulls.sql

\echo '======================================================================'
\echo 'ALL 10 TEST SUITES COMPLETED SUCCESSFULLY'
\echo '======================================================================'
