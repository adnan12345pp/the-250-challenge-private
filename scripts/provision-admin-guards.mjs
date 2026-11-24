// Pure checks for scripts/provision-admin.mjs. No network, no file access, no secrets printed: unit tested in
// provision-admin-guards.test.mjs.

// The only hosts the production admin script may talk to: https://<project-ref>.supabase.co
export function checkSupabaseUrl(value) {
  if (typeof value !== 'string' || value.trim() === '') return { ok: false, reason: 'SUPABASE_URL is missing.' };
  let url;
  try {
    url = new URL(value.trim());
  } catch {
    return { ok: false, reason: 'SUPABASE_URL is not a valid URL.' };
  }
  if (url.protocol !== 'https:') return { ok: false, reason: 'SUPABASE_URL must start with https://.' };
  if (url.username !== '' || url.password !== '') return { ok: false, reason: 'SUPABASE_URL must not contain credentials.' };
  if (url.port !== '') return { ok: false, reason: 'SUPABASE_URL must not set a port.' };
  const match = /^([a-z0-9]{10,40})\.supabase\.co$/.exec(url.hostname);
  if (!match) return { ok: false, reason: 'Refused: the host must be <project-ref>.supabase.co.' };
  return { ok: true, host: url.hostname, ref: match[1], origin: url.origin };
}

// Telling the script which project it is meant for stops a copy-paste of the wrong project's URL.
export function checkConfirmedRef(args, ref) {
  const index = args.indexOf('--confirm');
  const given = index >= 0 ? args[index + 1] : undefined;
  if (given === undefined) return { ok: false, reason: 'Pass --confirm <project-ref> (the part before .supabase.co).' };
  if (given !== ref) return { ok: false, reason: 'The --confirm value does not match the project in SUPABASE_URL.' };
  return { ok: true };
}

// Secret key: the new style (sb_secret_...) or the legacy service_role JWT. A publishable or anon key is refused: it
// cannot create users and its presence means the wrong value was pasted.
export function checkSecretKey(value) {
  if (typeof value !== 'string' || value.trim() === '') return { ok: false, reason: 'SUPABASE_SECRET_KEY is missing.' };
  const key = value.trim();
  if (key.startsWith('sb_publishable_')) return { ok: false, reason: 'SUPABASE_SECRET_KEY holds a publishable key.' };
  if (key.startsWith('sb_secret_') || /^eyJ[\w-]+\.[\w-]+\.[\w-]+$/.test(key)) return { ok: true };
  return { ok: false, reason: 'SUPABASE_SECRET_KEY does not look like a Supabase secret key.' };
}

// +91 mobile in E.164: +91 then ten digits starting 6 to 9 (the same shape the app signs up with).
export function checkAdminPhone(value) {
  if (typeof value !== 'string') return { ok: false, reason: 'ADMIN_PHONE is missing.' };
  const phone = value.trim();
  if (!/^\+91[6-9]\d{9}$/.test(phone)) return { ok: false, reason: 'ADMIN_PHONE must look like +919876543210.' };
  return { ok: true, phone };
}

export function checkTempPassword(value) {
  if (typeof value !== 'string' || value.length < 14) {
    return { ok: false, reason: 'ADMIN_TEMP_PASSWORD must be at least 14 characters.' };
  }
  if (/^\s|\s$/.test(value)) return { ok: false, reason: 'ADMIN_TEMP_PASSWORD must not start or end with a space.' };
  if (/^(.)\1+$/.test(value)) return { ok: false, reason: 'ADMIN_TEMP_PASSWORD is too simple.' };
  return { ok: true };
}

// KEY=value lines, # comments, optional matching quotes. Returns a plain object; never logs.
export function parseEnvText(text) {
  const out = {};
  for (const raw of String(text).split(/\r?\n/)) {
    const line = raw.trim();
    if (line === '' || line.startsWith('#')) continue;
    const eq = line.indexOf('=');
    if (eq < 1) continue;
    const key = line.slice(0, eq).trim();
    let value = line.slice(eq + 1).trim();
    if (value.length >= 2 && (value[0] === '"' || value[0] === "'") && value.endsWith(value[0])) value = value.slice(1, -1);
    out[key] = value;
  }
  return out;
}

// Everything in one call, so the script and the tests use the same path. Returns { ok, reason?, config? }.
export function readConfig(env, args) {
  const url = checkSupabaseUrl(env.SUPABASE_URL);
  if (!url.ok) return url;
  const confirmed = checkConfirmedRef(args, url.ref);
  if (!confirmed.ok) return confirmed;
  const key = checkSecretKey(env.SUPABASE_SECRET_KEY);
  if (!key.ok) return key;
  const phone = checkAdminPhone(env.ADMIN_PHONE);
  if (!phone.ok) return phone;
  const password = checkTempPassword(env.ADMIN_TEMP_PASSWORD);
  if (!password.ok) return password;
  return {
    ok: true,
    config: {
      origin: url.origin,
      ref: url.ref,
      secretKey: env.SUPABASE_SECRET_KEY.trim(),
      phone: phone.phone,
      password: env.ADMIN_TEMP_PASSWORD,
    },
  };
}
