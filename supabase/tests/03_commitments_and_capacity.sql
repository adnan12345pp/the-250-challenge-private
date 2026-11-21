-- Test Suite 03: Capacity, profile lifecycle, cycle snapshots, claim rules
BEGIN;

DO $$
DECLARE
  v_admin uuid := '11111111-1111-4111-a111-111111111111';
  v_a uuid := 'aaaaaaaa-aaaa-4aaa-aaaa-aaaaaaaaaaaa';
  v_b uuid := 'bbbbbbbb-bbbb-4bbb-bbbb-bbbbbbbbbbbb';
  v_c uuid := 'cccccccc-cccc-4ccc-cccc-cccccccccccc';
  v_cycle text := public.current_cycle_id();
  v_next text := public.next_cycle_id();
  v_pa uuid; v_pb uuid; v_pc uuid; v_pb2 uuid;
  v_claim uuid;
  v_res jsonb;
  v_n int;
  v_threw boolean;
BEGIN
  INSERT INTO auth.users (id, email, role, aud) VALUES
    (v_admin, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_a, 'a@alathariya.org', 'authenticated', 'authenticated'),
    (v_b, 'b@alathariya.org', 'authenticated', 'authenticated'),
    (v_c, 'c@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label) VALUES (v_admin, 'Test Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours)
  VALUES ('main_campaign', 48) ON CONFLICT (key) DO NOTHING;

  -- Precondition: clean database
  IF public.allocated_shares() <> 0 THEN
    RAISE EXCEPTION 'Precondition failed: database already has active commitments. Run supabase db reset first.';
  END IF;

  -- 1. A registers 3990 shares
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  v_res := public.register_donor_profile('Donor A', NULL, '+919876543201', 3990, true);
  v_pa := (v_res->>'profile_id')::uuid;

  -- 2. B: 11 shares must fail (only 10 left), 10 must succeed
  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);

  v_threw := false;
  BEGIN
    PERFORM public.register_donor_profile('Donor B', NULL, NULL, 11, true);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Not enough shares available%Remaining: 10%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: 11 shares accepted when only 10 remain.'; END IF;

  v_res := public.register_donor_profile('Donor B', NULL, NULL, 10, true);
  v_pb := (v_res->>'profile_id')::uuid;

  -- 3. C: 1 share must fail (4000 full)
  PERFORM set_config('request.jwt.claim.sub', v_c::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_c, 'role', 'authenticated')::text, true);

  v_threw := false;
  BEGIN
    PERFORM public.register_donor_profile('Donor C', NULL, NULL, 1, true);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Not enough shares available%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: registration accepted when campaign is full.'; END IF;

  -- 4. A deactivates (unpaid): immediate, frees 3990
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  v_res := public.deactivate_donor_profile(v_pa);
  IF v_res->>'status' <> 'DEACTIVATED' THEN
    RAISE EXCEPTION 'Assertion Failed: unpaid profile should deactivate immediately, got %', v_res;
  END IF;

  -- 5. C takes the freed 3990
  PERFORM set_config('request.jwt.claim.sub', v_c::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_c, 'role', 'authenticated')::text, true);

  v_res := public.register_donor_profile('Donor C', NULL, NULL, 3990, true);
  v_pc := (v_res->>'profile_id')::uuid;

  -- 6. A cannot reactivate (no capacity)
  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);

  v_threw := false;
  BEGIN
    PERFORM public.reactivate_donor_profile(v_pa);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Not enough shares available to reactivate%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: reactivation ignored capacity limit.'; END IF;

  -- 7. C deactivates, then A reactivates
  PERFORM set_config('request.jwt.claim.sub', v_c::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_c, 'role', 'authenticated')::text, true);
  PERFORM public.deactivate_donor_profile(v_pc);

  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_res := public.reactivate_donor_profile(v_pa);
  IF v_res->>'status' <> 'REACTIVATED' THEN
    RAISE EXCEPTION 'Assertion Failed: reactivation should succeed, got %', v_res;
  END IF;

  -- 8. Total allocated = 4000 (pa 3990 + pb 10)
  PERFORM set_config('role', 'postgres', true);
  IF public.allocated_shares() <> 4000 THEN
    RAISE EXCEPTION 'Assertion Failed: allocated shares expected 4000, got %', public.allocated_shares();
  END IF;

  -- 9. Admin initializes current cycle
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);

  v_res := public.initialize_cycle_commitments(v_cycle);
  IF (v_res->>'success')::boolean IS NOT TRUE OR (v_res->>'snapshots_created')::int <> 2 THEN
    RAISE EXCEPTION 'Assertion Failed: cycle init expected 2 snapshots, got %', v_res;
  END IF;

  v_res := public.initialize_cycle_commitments(v_cycle);
  IF (v_res->>'already_initialized')::boolean IS NOT TRUE THEN
    RAISE EXCEPTION 'Assertion Failed: re-initialization should be idempotent, got %', v_res;
  END IF;

  v_threw := false;
  BEGIN
    PERFORM public.initialize_cycle_commitments(v_next);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Only the current cycle%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: next cycle initialization was permitted.'; END IF;

  PERFORM set_config('role', 'postgres', true);
  IF NOT EXISTS (SELECT 1 FROM public.cycle_commitments
                 WHERE cycle_id = v_cycle AND donor_profile_id = v_pa
                   AND committed_shares = 3990 AND expected_amount = 997500.00) THEN
    RAISE EXCEPTION 'Assertion Failed: snapshot for A wrong or missing.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.cycle_commitments
                 WHERE cycle_id = v_cycle AND donor_profile_id = v_pb
                   AND committed_shares = 10 AND expected_amount = 2500.00) THEN
    RAISE EXCEPTION 'Assertion Failed: snapshot for B wrong or missing.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.cycle_commitments
             WHERE cycle_id = v_cycle AND donor_profile_id = v_pc) THEN
    RAISE EXCEPTION 'Assertion Failed: deactivated profile C got a snapshot.';
  END IF;

  -- 10. Same-month deactivate + reactivate keeps the snapshot untouched
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);

  PERFORM public.deactivate_donor_profile(v_pb);
  v_res := public.reactivate_donor_profile(v_pb);
  IF v_res->>'status' <> 'REACTIVATED' THEN
    RAISE EXCEPTION 'Assertion Failed: same-month reactivation failed, got %', v_res;
  END IF;

  PERFORM set_config('role', 'postgres', true);
  SELECT count(*) INTO v_n FROM public.cycle_commitments WHERE cycle_id = v_cycle AND donor_profile_id = v_pb;
  IF v_n <> 1 THEN
    RAISE EXCEPTION 'Assertion Failed: snapshot count for B expected 1, got %', v_n;
  END IF;

  -- 11. Late joiner gets a snapshot; old profile cannot reactivate without capacity
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);

  PERFORM public.deactivate_donor_profile(v_pb);
  v_res := public.register_donor_profile('Donor B2', NULL, NULL, 10, true);
  v_pb2 := (v_res->>'profile_id')::uuid;

  PERFORM set_config('role', 'postgres', true);
  IF NOT EXISTS (SELECT 1 FROM public.cycle_commitments
                 WHERE cycle_id = v_cycle AND donor_profile_id = v_pb2 AND committed_shares = 10) THEN
    RAISE EXCEPTION 'Assertion Failed: late joiner snapshot missing.';
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  v_threw := false;
  BEGIN
    PERFORM public.reactivate_donor_profile(v_pb);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Not enough shares available to reactivate%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: old profile reactivated beyond capacity.'; END IF;

  -- 12. Claim submit, then deactivate is blocked while PENDING
  v_res := public.submit_payment_claim(v_pb2, v_cycle, 'UPI');
  IF (v_res->>'success')::boolean IS NOT TRUE OR (v_res->>'amount')::numeric <> 2500.00 THEN
    RAISE EXCEPTION 'Assertion Failed: claim submit failed, got %', v_res;
  END IF;
  v_claim := (v_res->>'claim_id')::uuid;

  v_res := public.get_my_current_status(v_pb2);
  IF v_res->>'payment_status' <> 'PENDING' OR (v_res->>'can_pay')::boolean IS NOT FALSE THEN
    RAISE EXCEPTION 'Assertion Failed: status expected PENDING / can_pay false, got %', v_res;
  END IF;

  v_threw := false;
  BEGIN
    PERFORM public.deactivate_donor_profile(v_pb2);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Deactivation blocked%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: deactivation allowed with PENDING claim.'; END IF;

  -- 13. Users cannot read payment history; other accounts cannot read status
  -- (payment_claims has no client SELECT grant at all: the read is refused, not merely filtered to zero rows)
  BEGIN
    SELECT count(*) INTO v_n FROM public.payment_claims;
    RAISE EXCEPTION 'Assertion Failed: donor can read payment_claims (%).', v_n;
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  PERFORM set_config('request.jwt.claim.sub', v_a::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_a, 'role', 'authenticated')::text, true);
  v_threw := false;
  BEGIN
    PERFORM public.get_my_current_status(v_pb2);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%not found or unauthorized%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: A read B profile status.'; END IF;

  -- 14. Admin verifies; admin sees claims
  PERFORM set_config('request.jwt.claim.sub', v_admin::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin, 'role', 'authenticated')::text, true);
  PERFORM public.verify_payment_claim(v_claim, 'Verified in test');

  -- the admin sees claims through the admin RPC (no direct table read for any client role, admin included)
  SELECT count(*) INTO v_n FROM public.admin_list_payments(NULL, NULL, NULL, 50, 0) WHERE latest_claim_id IS NOT NULL;
  IF v_n < 1 THEN RAISE EXCEPTION 'Assertion Failed: admin cannot see claims through admin_list_payments.'; END IF;
  BEGIN
    SELECT count(*) INTO v_n FROM public.payment_claims;
    RAISE EXCEPTION 'Assertion Failed: admin can read payment_claims directly.';
  EXCEPTION WHEN insufficient_privilege THEN
    NULL;
  END;

  -- 15. After VERIFIED: deactivation is scheduled for next month, then cancelled by reactivate
  PERFORM set_config('request.jwt.claim.sub', v_b::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_b, 'role', 'authenticated')::text, true);

  v_res := public.get_my_current_status(v_pb2);
  IF v_res->>'payment_status' <> 'VERIFIED' THEN
    RAISE EXCEPTION 'Assertion Failed: status expected VERIFIED, got %', v_res;
  END IF;

  v_res := public.deactivate_donor_profile(v_pb2);
  IF v_res->>'status' <> 'SCHEDULED' OR v_res->>'effective_cycle' <> v_next THEN
    RAISE EXCEPTION 'Assertion Failed: expected SCHEDULED for next cycle, got %', v_res;
  END IF;

  PERFORM set_config('role', 'postgres', true);
  IF NOT EXISTS (SELECT 1 FROM public.donor_profiles WHERE id = v_pb2 AND is_active = true) THEN
    RAISE EXCEPTION 'Assertion Failed: profile should stay active until next cycle.';
  END IF;

  PERFORM set_config('role', 'authenticated', true);
  v_res := public.reactivate_donor_profile(v_pb2);
  IF v_res->>'status' <> 'SCHEDULED_DEACTIVATION_CANCELLED' THEN
    RAISE EXCEPTION 'Assertion Failed: expected cancel of scheduled deactivation, got %', v_res;
  END IF;

  -- 16. Duplicate claim after VERIFIED rejected
  v_threw := false;
  BEGIN
    PERFORM public.submit_payment_claim(v_pb2, v_cycle, 'UPI');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%already exists%' THEN v_threw := true;
    ELSE RAISE EXCEPTION 'Unexpected error: %', SQLERRM; END IF;
  END;
  IF NOT v_threw THEN RAISE EXCEPTION 'Assertion Failed: duplicate claim after VERIFIED was permitted.'; END IF;

  RAISE NOTICE 'Test Suite 03: Capacity, lifecycle, snapshot and claim rule checks PASSED.';
END;
$$;

ROLLBACK;