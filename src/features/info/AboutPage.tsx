import { copy } from '../../content/copy';
import { InstallCard } from '../install/InstallCard';
import { InfoPage } from './InfoPage';

// /about
export function AboutPage() {
  return <InfoPage title={copy.pages.about.title} sections={copy.pages.about.sections} after={<InstallCard placement="full" />} />;
}
