import { describe, expect, it } from 'vitest';
import full from '../supabase/tests/16_grants_guard.sql?raw';
import readonly from '../supabase/ops/grants-check-readonly.sql?raw';

// "v_name text[] := ARRAY[ 'a', 'b' ];" -> sorted list of the quoted names
function list(sql, name) {
  const match = new RegExp(`${name}\\s+text\\[\\]\\s*:=\\s*ARRAY\\[([\\s\\S]*?)\\];`).exec(sql);
  if (!match) throw new Error(`list ${name} not found`);
  return [...match[1].matchAll(/'([^']+)'/g)].map((m) => m[1]).sort();
}

const NAMES = [
  'v_known_tables',
  'v_select_authenticated',
  'v_fn_anon',
  'v_fn_auth',
  'v_fn_admin',
  'v_fn_internal',
  'v_fn_trigger',
  'v_fn_platform',
];

// the SQL without comments and string literals, so words in a message do not count
function code(sql) {
  return sql
    .replace(/--[^\n]*/g, '')
    .replace(/E?'(?:[^']|'')*'/g, "''")
    .toLowerCase();
}

describe('grants-check-readonly.sql', () => {
  it('has the same decisions as the full test 16 (so the two cannot drift apart)', () => {
    for (const name of NAMES) {
      const a = list(full, name);
      expect(a.length, name).toBeGreaterThan(0);
      expect(list(readonly, name), name).toEqual(a);
    }
  });

  it('allowlists exactly one platform function, by exact signature, and still checks its grants', () => {
    for (const sql of [full, readonly]) {
      expect(list(sql, 'v_fn_platform')).toEqual(['rls_auto_enable()']);
      expect(sql).toContain('IF r.sig = ANY (v_fn_platform) THEN');
      for (const who of ['PUBLIC', 'anon', 'authenticated']) {
        expect(sql).toContain(`${who} can execute platform function %s`);
      }
      // the platform list is never required to exist (a server without the function passes)
      expect(sql).not.toMatch(/v_fn_anon \|\| v_fn_auth \|\| v_fn_admin \|\| v_fn_internal \|\| v_fn_trigger \|\| v_fn_platform/);
      // no pattern or wildcard matching on function names
      expect(sql).not.toMatch(/r\.sig\s+(LIKE|ILIKE|~)/i);
    }
  });

  it('test 16 proves the platform rule: PUBLIC fails, locked down passes, similar names stay undecided', () => {
    expect(full).toContain('PUBLIC can execute platform function rls_auto_enable()');
    expect(full).toContain('function without a decision: rls_auto_enable(integer)');
    expect(full).toContain('function without a decision: rls_auto_enable_x()');
    expect(full).toContain('to_regprocedure(\'public.rls_auto_enable()\')');
  });

  it('writes nothing: no INSERT, UPDATE, DELETE, TRUNCATE, CREATE, ALTER, DROP, GRANT or REVOKE statements', () => {
    const body = code(readonly);
    for (const word of ['insert into', 'update ', 'delete from', 'truncate', 'create ', 'alter ', 'drop ', 'grant ', 'revoke ']) {
      // "update" and "create" also appear as privilege names inside has_*_privilege calls (quoted, so stripped above)
      expect(body.includes(word), word).toBe(false);
    }
  });

  it('switches the transaction to read-only and has no fixtures, helpers or meta-test', () => {
    expect(readonly).toContain("set_config('transaction_read_only', 'on', true)");
    expect(readonly).not.toMatch(/auth\.users|_t_as|_t_expect|meta-test failed|ROLLBACK;/);
  });

  it('prints a clear PASSED line and fails loudly otherwise', () => {
    expect(readonly).toContain('Grants check (read-only): PASSED');
    expect(readonly).toContain('RAISE EXCEPTION');
  });
});
