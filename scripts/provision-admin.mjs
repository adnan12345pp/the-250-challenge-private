// ==============================================================================
// Script: scripts/provision-admin.mjs
// Project: The 250 Challenge (Al Athariya Educational Trust)
// ==============================================================================
// Purpose:
//   Creates the ONE shared admin login on a HOSTED Supabase project (staging or production), before the site URL is
//   announced (a phone number can be registered by anyone until the admin owns it).
//
// Usage (project root):
//   1. Create .env.provision.local (git-ignored by the .env.*.local rule) with:
//        SUPABASE_URL=https://<project-ref>.supabase.co
//        SUPABASE_SECRET_KEY=<the project's secret key>
//        ADMIN_PHONE=+91XXXXXXXXXX
//        ADMIN_TEMP_PASSWORD=<at least 14 characters, one-time>
//   2. node scripts/provision-admin.mjs --confirm <project-ref>
//   3. Delete .env.provision.local. The first login at /login forces a new password.
//
// Safety:
//   - Refuses any host that is not https://<project-ref>.supabase.co, and any --confirm that does not match it.
//   - Refuses when the phone already has a login or when public.admin_account already has a row (one shared admin).
//   - If registering the admin fails after the login was created, the new login is deleted again.
//   - Prints no password, key, or token. Authorization is public.admin_account only (no metadata roles).
// ==============================================================================

import { createClient } from '@supabase/supabase-js';
import * as fs from 'node:fs';
import * as path from 'node:path';
import { parseEnvText, readConfig } from './provision-admin-guards.mjs';

const ENV_FILE = '.env.provision.local';

function fail(message) {
  console.error(`[provision-admin] ${message}`);
  process.exit(1);
}

const envPath = path.resolve(process.cwd(), ENV_FILE);
if (!fs.existsSync(envPath)) fail(`${ENV_FILE} not found. See the usage notes at the top of this script.`);

const checked = readConfig(parseEnvText(fs.readFileSync(envPath, 'utf-8')), process.argv.slice(2));
if (!checked.ok) fail(checked.reason);
const { origin, ref, secretKey, phone, password } = checked.config;

const admin = createClient(origin, secretKey, { auth: { autoRefreshToken: false, persistSession: false } });

async function findUserByPhone() {
  const perPage = 100;
  for (let page = 1; page <= 50; page += 1) {
    const { data, error } = await admin.auth.admin.listUsers({ page, perPage });
    if (error) fail(`Could not list users: ${error.message}`);
    const users = data?.users ?? [];
    // the API stores the number with or without the leading plus; compare digits
    const wanted = phone.replace(/\D/g, '');
    if (users.some((u) => (u.phone ?? '').replace(/\D/g, '') === wanted)) return true;
    if (users.length < perPage) return false;
  }
  return true; // more than 5000 logins: do not guess, treat as taken
}

async function main() {
  console.log(`[provision-admin] Project ${ref}.`);

  const existing = await admin.from('admin_account').select('user_id', { count: 'exact', head: true });
  if (existing.error) fail(`Could not read admin_account: ${existing.error.message}`);
  if ((existing.count ?? 0) > 0) fail('An admin already exists in public.admin_account. Nothing was changed.');

  if (await findUserByPhone()) fail('That phone number already has a login. Nothing was changed.');

  const created = await admin.auth.admin.createUser({
    phone,
    password,
    phone_confirm: true,
    user_metadata: { must_change_password: true },
  });
  if (created.error || !created.data?.user) fail(`Could not create the login: ${created.error?.message ?? 'no user returned'}`);
  const userId = created.data.user.id;

  const inserted = await admin.from('admin_account').insert({ user_id: userId, label: 'Trust Officers Shared Admin' });
  if (inserted.error) {
    const removed = await admin.auth.admin.deleteUser(userId);
    fail(
      `Could not register the admin (${inserted.error.message}). ` +
        (removed.error ? `The new login ${userId} is still there: delete it by hand.` : 'The new login was removed again.'),
    );
  }

  console.log('[provision-admin] Admin created and registered in public.admin_account.');
  console.log(`[provision-admin] Login phone: ${phone}`);
  console.log('[provision-admin] Next: delete .env.provision.local, then log in at /login (a new password is forced).');
}

main().catch((error) => fail(`Unexpected error: ${error instanceof Error ? error.message : 'unknown'}`));
