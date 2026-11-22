import { copy, fill } from '../../content/copy';
import { formatNumber } from '../../lib/format';
import { PAGE_SIZE, pageCount, pageRange } from './queue';
import './admin.css';

interface PagerProps {
  page: number;
  total: number;
  rowsOnPage: number;
  // page 1 is sent as null (no ?page=)
  onPage: (page: string | null) => void;
}

// Previous / Next with "Showing 26-50 of 60". Nothing is shown when everything fits on one page.
export function Pager({ page, total, rowsOnPage, onPage }: PagerProps) {
  if (total <= PAGE_SIZE) return null;
  const range = pageRange(page, rowsOnPage);
  const pages = pageCount(total);
  return (
    <nav className="pager" aria-label={copy.admin.payments.pager.showing}>
      <button type="button" className="btn btn--secondary" disabled={page <= 1} onClick={() => onPage(page - 1 === 1 ? null : String(page - 1))}>
        {copy.admin.payments.pager.previous}
      </button>
      <p className="pager__text">
        {fill(copy.admin.payments.pager.showing, {
          from: formatNumber(range.from),
          to: formatNumber(range.to),
          total: formatNumber(total),
        })}
      </p>
      <button type="button" className="btn btn--secondary" disabled={page >= pages} onClick={() => onPage(String(page + 1))}>
        {copy.admin.payments.pager.next}
      </button>
    </nav>
  );
}
