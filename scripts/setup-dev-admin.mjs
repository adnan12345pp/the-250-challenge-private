// ==============================================================================
// Script: scripts/setup-dev-admin.mjs
// Project: The 250 Challenge (Al Athariya Educational Trust)
// ==============================================================================
// Purpose:
// Provisions the shared administrative user for local development using the
// Supabase service-role key. Pre-confirms the phone number to skip SMS verification.
//
// Usage:
//   node scripts/setup-dev-admin.mjs
//
// Security Requirements:
//   - Strictly restricted to local development environments (127.0.0.1 / localhost).
//   - Remote or production Supabase instances are rejected with an immediate exit.
//   - Paginates through auth.admin.listUsers() to locate existing accounts.
//   - Does not overwrite existing user passwords automatically.
//   - Never logs passwords or service-role keys.
//   - Authorization relies exclusively on public.admin_account (no user metadata roles).
// ==============================================================================

import { createClient } from '@supabase/supabase-js';
import * as fs from 'fs';
import * as path from 'path';

// Load .env.local if present
const envPath = path.resolve(process.cwd(), '.env.local');
if (fs.existsSync(envPath)) {
  const envContent = fs.readFileSync(envPath, 'utf-8');
  for (const line of envContent.split('\n')) {
    const trimmed = line.trim();
    if (trimmed && !trimmed.startsWith('#') && trimmed.includes('=')) {
      const [key, ...values] = trimmed.split('=');
      process.env[key.trim()] = values.join('=').trim();
    }
  }
}

const supabaseUrl = process.env.VITE_SUPABASE_URL || 'http://127.0.0.1:54321';
const serviceRoleKey = process.env.SUPABASE_SERVICE_ROLE_KEY;
const adminPhone = process.env.DEV_ADMIN_PHONE;
const adminPassword = process.env.DEV_ADMIN_PASSWORD;

// 1. Enforce strict local-environment restriction
try {
  const parsedUrl = new URL(supabaseUrl);
  const isLocalHost = ['127.0.0.1', 'localhost'].includes(parsedUrl.hostname);
  if (!isLocalHost) {
    console.error('FATAL: setup-dev-admin.mjs is strictly restricted to local development environments.');
    console.error(`Rejected host: ${parsedUrl.hostname}`);
    console.error('This script must NEVER be executed against remote or production Supabase instances.');
    process.exit(1);
  }
} catch (urlErr) {
  console.error('FATAL: Invalid VITE_SUPABASE_URL configured.');
  process.exit(1);
}

if (!serviceRoleKey) {
  console.error('ERROR: SUPABASE_SERVICE_ROLE_KEY is required in .env.local (never commit this key).');
  process.exit(1);
}

if (!adminPhone || !adminPhone.match(/^\+?[0-9]{10,15}$/)) {
  console.error('ERROR: DEV_ADMIN_PHONE must be explicitly configured in .env.local (e.g., +919000000000).');
  process.exit(1);
}

if (!adminPassword || adminPassword.length < 12) {
  console.error('ERROR: DEV_ADMIN_PASSWORD must be explicitly configured in .env.local (minimum 12 characters). Hardcoded fallbacks are prohibited.');
  process.exit(1);
}

const supabaseAdmin = createClient(supabaseUrl, serviceRoleKey, {
  auth: { autoRefreshToken: false, persistSession: false },
});

async function setupDevAdmin() {
  console.log(`[setup-dev-admin] Connecting to local Supabase at ${supabaseUrl}...`);

  // Paginated user lookup to find if admin user already exists
  let adminUser = null;
  let page = 1;
  const perPage = 50;

  while (!adminUser) {
    const { data: pageData, error: listError } = await supabaseAdmin.auth.admin.listUsers({
      page,
      perPage,
    });

    if (listError) {
      console.error('Failed to list users:', listError.message);
      process.exit(1);
    }

    const users = pageData?.users || [];
    adminUser = users.find((u) => u.phone === adminPhone);

    if (adminUser || users.length < perPage) {
      break;
    }
    page++;
  }

  if (!adminUser) {
    console.log(`[setup-dev-admin] Creating shared admin account with phone ${adminPhone}...`);
    // Note: Authorization is strictly derived from public.admin_account, NOT user_metadata
    const { data: createData, error: createError } = await supabaseAdmin.auth.admin.createUser({
      phone: adminPhone,
      password: adminPassword,
      phone_confirm: true,
    });

    if (createError) {
      console.error('Failed to create admin user:', createError.message);
      process.exit(1);
    }
    adminUser = createData.user;
    console.log(`[setup-dev-admin] Admin auth user created (UUID: ${adminUser.id})`);
  } else {
    console.log(`[setup-dev-admin] Admin auth user already exists (UUID: ${adminUser.id})`);
    console.log('[setup-dev-admin] Existing user password preserved (automatic password overwrite disabled).');
  }

  // Ensure entry in public.admin_account (authoritative authorization source)
  const { data: existingEntry, error: checkError } = await supabaseAdmin
    .from('admin_account')
    .select('user_id')
    .eq('user_id', adminUser.id)
    .maybeSingle();

  if (checkError) {
    console.error('Failed to check admin_account table:', checkError.message);
    process.exit(1);
  }

  if (!existingEntry) {
    console.log('[setup-dev-admin] Registering admin in public.admin_account...');
    const { error: insertError } = await supabaseAdmin.from('admin_account').insert({
      user_id: adminUser.id,
      label: 'Trust Officers Shared Admin (Dev)',
    });

    if (insertError) {
      console.error('Failed to register admin_account:', insertError.message);
      process.exit(1);
    }
    console.log('[setup-dev-admin] Registered successfully in public.admin_account.');
  } else {
    console.log('[setup-dev-admin] Already registered in public.admin_account.');
  }

  console.log('\n=============================================================');
  console.log('Shared Development Admin Ready:');
  console.log(`  Phone:    ${adminPhone}`);
  console.log('  Password: [REDACTED - Configured in .env.local]');
  console.log('  Auth:     public.admin_account verified');
  console.log('=============================================================\n');
}

setupDevAdmin().catch((err) => {
  console.error('Unexpected error:', err.message || err);
  process.exit(1);
});
