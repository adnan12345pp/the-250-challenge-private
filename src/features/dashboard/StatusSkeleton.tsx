import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';

// Loading placeholder with the same structure as StatusCard (with one notice line, the common case), so the
// card does not change height when the status arrives. The real texts are used, hidden, so they wrap the same.
export function StatusSkeleton() {
  return (
    <Card className="status-card">
      <span className="visually-hidden" role="status">
        {copy.states.loading}
      </span>
      <div className="status-card__head">
        <div>
          <h2 className="status-card__name ghost-text" aria-hidden="true">
            &nbsp;
          </h2>
          <p className="status-card__sub ghost-text" aria-hidden="true">
            &nbsp;
          </p>
        </div>
        <span className="status-chip ghost-text" aria-hidden="true">
          {copy.status.notPaid}
        </span>
      </div>
      <p className="status-card__month ghost-text" aria-hidden="true">
        &nbsp;
      </p>
      <dl className="status-card__figures ghost-text" aria-hidden="true">
        <div>
          <dt>{copy.dashboard.sharesLabel}</dt>
          <dd>0</dd>
        </div>
        <div>
          <dt>{copy.dashboard.amountLabel}</dt>
          <dd>0</dd>
        </div>
      </dl>
      <div className="notice notice--info ghost-text" aria-hidden="true">
        <div className="notice__body">{copy.dashboard.notOpen}</div>
      </div>
    </Card>
  );
}
