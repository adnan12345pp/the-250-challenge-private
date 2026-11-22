import { useCallback } from 'react';
import { Card } from '../../components/ui/Card';
import { ErrorState } from '../../components/ui/ErrorState';
import { copy } from '../../content/copy';
import { getDirectory } from './api';
import { useListParams } from './listParams';
import { Pager } from './Pager';
import { ProfileCard } from './ProfileCard';
import { DIRECTORY_FILTERS, parseDirectoryFilter, type DirectoryRow } from './profiles';
import { useKeptRemote } from './useKeptRemote';
import './admin.css';

// Same card with placeholder text, so the first load has the height of a real page of profiles.
const GHOST_ROW: DirectoryRow = {
  profile_id: 'ghost',
  full_name: 'Placeholder Name',
  care_of: 'Placeholder',
  phone_number: '+919876543210',
  payment_ref: 'ABCDEF',
  shares: 2,
  next_shares: null,
  status: 'ACTIVE',
  joined_at: '2026-11-01T10:00:00+00:00',
  has_login: true,
  login_profile_count: 2,
};

// /admin/profiles: every donor profile, with search, a status filter, details and Reset password.
export function ProfilesPage() {
  const { params, search, page, text, setText, update } = useListParams();
  const filter = parseDirectoryFilter(params.get('status'));

  const load = useCallback(() => getDirectory({ filter, search, page }), [filter, search, page]);
  const list = useKeptRemote(load);
  const rows = list.data?.rows ?? [];
  const total = list.data?.total ?? 0;
  const busy = list.loading && list.data !== null;

  return (
    <>
      <h1 className="admin-title">{copy.admin.profiles.title}</h1>
      <p className="admin-intro">{copy.admin.profiles.intro}</p>

      <div className="admin-filters" role="group" aria-label={copy.admin.profiles.filters.label}>
        {DIRECTORY_FILTERS.map((value) => (
          <button
            key={value}
            type="button"
            className={value === filter ? 'filter-chip is-active' : 'filter-chip'}
            aria-pressed={value === filter}
            onClick={() => update({ status: value === 'ALL' ? null : value, page: null })}
          >
            {copy.admin.profiles.filters[value]}
          </button>
        ))}
      </div>

      <div className="admin-search">
        <label className="admin-search__label" htmlFor="admin-search">
          {copy.admin.profiles.searchLabel}
        </label>
        <input
          id="admin-search"
          className="admin-input"
          type="search"
          inputMode="search"
          autoComplete="off"
          placeholder={copy.admin.profiles.searchPlaceholder}
          value={text}
          onChange={(event) => setText(event.target.value)}
        />
      </div>

      {list.error && (
        <Card>
          <ErrorState message={copy.states.error} onRetry={list.reload} />
        </Card>
      )}

      {list.data === null && !list.error && (
        <>
          <span className="visually-hidden" role="status">
            {copy.states.loading}
          </span>
          <ul className="admin-list">
            {[0, 1, 2].map((i) => (
              <ProfileCard key={i} ghost row={GHOST_ROW} />
            ))}
          </ul>
        </>
      )}

      {list.data !== null && rows.length === 0 && !list.error && (
        <Card>
          <p className="admin-intro">{search !== '' ? copy.admin.profiles.emptySearch : copy.admin.profiles.empty}</p>
        </Card>
      )}

      {rows.length > 0 && (
        <>
          <ul className={busy ? 'admin-list is-busy' : 'admin-list'} aria-busy={busy}>
            {rows.map((row) => (
              <ProfileCard key={row.profile_id} row={row} onChanged={list.reload} />
            ))}
          </ul>
          <Pager page={page} total={total} rowsOnPage={rows.length} onPage={(value) => update({ page: value })} />
        </>
      )}
    </>
  );
}
