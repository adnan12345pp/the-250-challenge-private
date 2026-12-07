import { Card } from '../../components/ui/Card';
import { TextWithOfficePhones } from '../../components/ui/TextWithOfficePhones';
import { copy } from '../../content/copy';
import './info.css';

// The screen shown when something crashes while drawing a page. No error text, stack or details are shown to the
// visitor and nothing is logged here. Plain anchors (not router links) so it also works when the router itself failed.
export function CrashScreen() {
  return (
    <div className="info-page info-page--single">
      <main>
        <Card className="info-card">
          <div className="info-card" role="alert">
            <h1 className="info-card__title">{copy.pages.crash.title}</h1>
            <p className="info-section__text">
              <TextWithOfficePhones text={copy.pages.crash.body} />
            </p>
          </div>
          <button type="button" className="btn btn--primary btn--block" onClick={() => window.location.reload()}>
            {copy.pages.crash.reload}
          </button>
          <a className="btn btn--secondary btn--block" href="/home">
            {copy.pages.crash.home}
          </a>
        </Card>
      </main>
    </div>
  );
}
