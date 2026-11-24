import { copy } from '../../content/copy';
import { InfoPage } from './InfoPage';

// /about
export function AboutPage() {
  return <InfoPage title={copy.pages.about.title} sections={copy.pages.about.sections} />;
}
