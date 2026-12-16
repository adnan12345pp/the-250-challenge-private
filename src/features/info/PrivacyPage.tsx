import trustCommunity from '../../assets/trust-community.webp';
import { copy } from '../../content/copy';
import { InfoPage } from './InfoPage';

// /privacy: what is stored, why, who sees it, how long, how to ask for a correction.
export function PrivacyPage() {
  return (
    <InfoPage
      title={copy.pages.privacy.title}
      updated={copy.pages.privacy.updated}
      sections={copy.pages.privacy.sections}
      imageSrc={trustCommunity}
    />
  );
}
