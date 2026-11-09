-- ==============================================================================
-- Test Suite 10: Edge Cases, NULL Inputs & Boundary Validation
-- Project: The 250 Challenge (Al Athariya Educational Trust)
-- ==============================================================================
-- Scope:
-- 1. Setup complete prerequisites for payment claims (profile, cycle, commitment, snapshot).
-- 2. Explicit rejection of NULL, empty, and invalid inputs in submit_payment_claim().
-- 3. Boundary and format validation in submit_guest_donation() (min 10.00, max 500000.00, no fractional paise).
-- 4. Rejection and reversal reason length validation (>= 5 chars, non-null) using boolean-flag assertions.
-- 5. Malformed cycle ID format validation in initialize_cycle_commitments().
-- 6. Cross-entity collision prevention in transaction_reference_registry.
-- ==============================================================================

BEGIN;

DO $$
DECLARE
  v_admin_id uuid := '11111111-1111-4111-a111-111111111111';
  v_donor_id uuid := 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee';
  v_profile_id uuid;
  v_comm_id uuid;
  v_curr_cycle text := to_char(now() AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM');
  v_claim_id uuid;
  v_verified_id uuid;
  v_donation_id uuid;
  v_res jsonb;
  v_threw_expected boolean;
BEGIN
  -- Setup test users
  INSERT INTO auth.users (id, email, role, aud)
  VALUES 
    (v_admin_id, 'admin@alathariya.org', 'authenticated', 'authenticated'),
    (v_donor_id, 'donor_edge@alathariya.org', 'authenticated', 'authenticated')
  ON CONFLICT (id) DO NOTHING;

  INSERT INTO public.admin_account (user_id, label)
  VALUES (v_admin_id, 'Test Suite Shared Admin')
  ON CONFLICT (user_id) DO NOTHING;

  INSERT INTO public.campaign_admin_settings (key, reminder_cooldown_hours, waitlist_offer_expiry_hours)
  VALUES ('main_campaign', 48, 48)
  ON CONFLICT (key) DO NOTHING;

  -- 1. Setup valid prerequisites
  INSERT INTO public.campaign_cycles (id, label, start_date, end_date, is_active, initialization_status)
  VALUES (v_curr_cycle, 'Current Cycle', CURRENT_DATE, CURRENT_DATE + 30, true, 'INITIALIZED')
  ON CONFLICT (id) DO UPDATE SET is_active = true, initialization_status = 'INITIALIZED';

  INSERT INTO public.donor_profiles (id, account_id, full_name, phone_number, is_active)
  VALUES (gen_random_uuid(), v_donor_id, 'Edge Case Donor', '+919876543290', true)
  RETURNING id INTO v_profile_id;

  INSERT INTO public.commitments (id, donor_profile_id, shares_count, status, start_cycle_id)
  VALUES (gen_random_uuid(), v_profile_id, 4, 'ACTIVE', v_curr_cycle)
  RETURNING id INTO v_comm_id;

  INSERT INTO public.cycle_commitments (cycle_id, donor_profile_id, commitment_id, committed_shares, expected_amount)
  VALUES (v_curr_cycle, v_profile_id, v_comm_id, 4, 1000.00);

  -- =========================================================================
  -- 2. NULL and invalid input testing in submit_payment_claim()
  -- =========================================================================
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_donor_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_donor_id, 'role', 'authenticated')::text, true);

  -- 2a. NULL donor profile ID
  v_threw_expected := false;
  BEGIN
    PERFORM public.submit_payment_claim(NULL, v_curr_cycle, 'UPI', 'TXNNULL001');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Donor profile ID is required%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on NULL profile ID: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: NULL donor profile ID was unexpectedly accepted.';
  END IF;

  -- 2b. NULL cycle ID
  v_threw_expected := false;
  BEGIN
    PERFORM public.submit_payment_claim(v_profile_id, NULL, 'UPI', 'TXNNULL002');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Cycle ID is required%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on NULL cycle ID: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: NULL cycle ID was unexpectedly accepted.';
  END IF;

  -- 2c. NULL payment method
  v_threw_expected := false;
  BEGIN
    PERFORM public.submit_payment_claim(v_profile_id, v_curr_cycle, NULL, 'TXNNULL003');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Payment method is required and must be UPI or BANK_TRANSFER%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on NULL payment method: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: NULL payment method was unexpectedly accepted.';
  END IF;

  -- 2d. Invalid payment method ('CHEQUE')
  v_threw_expected := false;
  BEGIN
    PERFORM public.submit_payment_claim(v_profile_id, v_curr_cycle, 'CHEQUE', 'TXNNULL004');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Payment method is required and must be UPI or BANK_TRANSFER%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on invalid payment method CHEQUE: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: Invalid payment method CHEQUE was unexpectedly accepted.';
  END IF;

  -- 2e. NULL transaction reference
  v_threw_expected := false;
  BEGIN
    PERFORM public.submit_payment_claim(v_profile_id, v_curr_cycle, 'UPI', NULL);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Transaction reference number is required%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on NULL transaction reference: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: NULL transaction reference was unexpectedly accepted.';
  END IF;

  -- 2f. Short transaction reference (< 4 chars)
  v_threw_expected := false;
  BEGIN
    PERFORM public.submit_payment_claim(v_profile_id, v_curr_cycle, 'UPI', 'TX');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%at least 4 characters%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on short transaction reference: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: Short transaction reference (< 4 chars) was unexpectedly accepted.';
  END IF;

  -- =========================================================================
  -- 3. Boundary and format validation in submit_guest_donation()
  -- (Returns JSONB error objects, not SQL exceptions)
  -- =========================================================================
  PERFORM set_config('role', 'anon', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', '{"role": "anon"}', true);
  PERFORM set_config('request.headers', '{"cf-connecting-ip": "198.51.100.1"}', true);

  -- 3a. Amount < 10.00 (e.g. 9.99)
  v_res := public.submit_guest_donation('Guest Low', '+919876543291', NULL, 9.99, 'UPI', 'TXNLOW001');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_AMOUNT' THEN
    RAISE EXCEPTION 'Assertion Failed: Amount < 10.00 should return INVALID_AMOUNT, got: %', v_res;
  END IF;

  -- 3b. Amount > 500,000.00 (e.g. 500000.01)
  v_res := public.submit_guest_donation('Guest High', '+919876543292', NULL, 500000.01, 'UPI', 'TXNHIGH001');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_AMOUNT' THEN
    RAISE EXCEPTION 'Assertion Failed: Amount > 500,000.00 should return INVALID_AMOUNT, got: %', v_res;
  END IF;

  -- 3c. Fractional paise (e.g. 250.555)
  v_res := public.submit_guest_donation('Guest Paise', '+919876543293', NULL, 250.555, 'UPI', 'TXNFRACT001');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_AMOUNT' THEN
    RAISE EXCEPTION 'Assertion Failed: Fractional paise should return INVALID_AMOUNT, got: %', v_res;
  END IF;

  -- 3d. NULL name
  v_res := public.submit_guest_donation(NULL, '+919876543294', NULL, 250.00, 'UPI', 'TXNNAME001');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_NAME' THEN
    RAISE EXCEPTION 'Assertion Failed: NULL name should return INVALID_NAME, got: %', v_res;
  END IF;

  -- 3e. Name < 2 characters
  v_res := public.submit_guest_donation('A', '+919876543294', NULL, 250.00, 'UPI', 'TXNNAME002');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_NAME' THEN
    RAISE EXCEPTION 'Assertion Failed: Name < 2 chars should return INVALID_NAME, got: %', v_res;
  END IF;

  -- 3f. NULL phone number
  v_res := public.submit_guest_donation('Valid Name', NULL, NULL, 250.00, 'UPI', 'TXNPHONE001');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_PHONE' THEN
    RAISE EXCEPTION 'Assertion Failed: NULL phone should return INVALID_PHONE, got: %', v_res;
  END IF;

  -- 3g. Invalid phone format
  v_res := public.submit_guest_donation('Valid Name', '12345', NULL, 250.00, 'UPI', 'TXNPHONE002');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_PHONE' THEN
    RAISE EXCEPTION 'Assertion Failed: Invalid phone format should return INVALID_PHONE, got: %', v_res;
  END IF;

  -- 3h. NULL payment method
  v_res := public.submit_guest_donation('Valid Name', '+919876543294', NULL, 250.00, NULL, 'TXNMETHOD001');
  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'INVALID_METHOD' THEN
    RAISE EXCEPTION 'Assertion Failed: NULL payment method should return INVALID_METHOD, got: %', v_res;
  END IF;

  -- =========================================================================
  -- 4. Reason validation in Admin rejection & reversal functions
  -- =========================================================================
  -- Submit a valid claim first
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_donor_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_donor_id, 'role', 'authenticated')::text, true);

  v_res := public.submit_payment_claim(v_profile_id, v_curr_cycle, 'UPI', 'TXNREASON001');
  v_claim_id := (v_res->>'claim_id')::uuid;

  -- Verify it as Admin to test reversal reasons
  PERFORM set_config('role', 'authenticated', true);
  PERFORM set_config('request.jwt.claim.sub', v_admin_id::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', v_admin_id, 'role', 'authenticated')::text, true);

  v_res := public.verify_payment_claim(v_claim_id, 'Verified');
  v_verified_id := (v_res->>'verified_payment_id')::uuid;

  -- 4a. Reverse verified payment with reason < 5 chars (must fail)
  v_threw_expected := false;
  BEGIN
    PERFORM public.reverse_verified_payment(v_verified_id, 'Bad');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%at least 5 characters%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on short reversal reason: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: Short reversal reason was unexpectedly accepted.';
  END IF;

  -- 4b. Reverse verified payment with NULL reason (must fail)
  v_threw_expected := false;
  BEGIN
    PERFORM public.reverse_verified_payment(v_verified_id, NULL);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%at least 5 characters%' OR SQLERRM LIKE '%required%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on NULL reversal reason: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: NULL reversal reason was unexpectedly accepted.';
  END IF;

  -- =========================================================================
  -- 5. Malformed cycle ID format validation in initialize_cycle_commitments()
  -- =========================================================================
  -- 5a. Month 13
  v_threw_expected := false;
  BEGIN
    PERFORM public.initialize_cycle_commitments('2026-13');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Invalid cycle ID format%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on month 13: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: Month 13 was unexpectedly accepted.';
  END IF;

  -- 5b. Month 00
  v_threw_expected := false;
  BEGIN
    PERFORM public.initialize_cycle_commitments('2026-00');
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Invalid cycle ID format%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on month 00: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: Month 00 was unexpectedly accepted.';
  END IF;

  -- 5c. NULL cycle ID
  v_threw_expected := false;
  BEGIN
    PERFORM public.initialize_cycle_commitments(NULL);
  EXCEPTION WHEN OTHERS THEN
    IF SQLERRM LIKE '%Invalid cycle ID format%' THEN
      v_threw_expected := true;
    ELSE
      RAISE EXCEPTION 'Unexpected error thrown on NULL cycle ID: %', SQLERRM;
    END IF;
  END;

  IF NOT v_threw_expected THEN
    RAISE EXCEPTION 'Assertion Failed: NULL cycle ID was unexpectedly accepted.';
  END IF;

  -- =========================================================================
  -- 6. Cross-entity duplicate reference check in transaction_reference_registry
  -- =========================================================================
  -- Reference 'TXNREASON001' is already locked by the payment claim in step 4.
  -- An anonymous guest donation attempting to reuse 'TXNREASON001' must fail.
  PERFORM set_config('role', 'anon', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', '{"role": "anon"}', true);
  PERFORM set_config('request.headers', '{"cf-connecting-ip": "198.51.100.99"}', true);

  v_res := public.submit_guest_donation(
    'Collision Guest', '+919876543295', NULL, 100.00, 'UPI', 'TXNREASON001'
  );

  IF (v_res->>'success')::boolean IS NOT FALSE OR v_res->>'error' != 'DUPLICATE_REFERENCE' THEN
    RAISE EXCEPTION 'Assertion Failed: Guest donation reusing claim reference should return DUPLICATE_REFERENCE, got: %', v_res;
  END IF;

  RAISE NOTICE 'Test Suite 10: Edge cases, NULL inputs, and boundary checks PASSED.';
END;
$$;

ROLLBACK;
