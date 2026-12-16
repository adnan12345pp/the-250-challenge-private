import { useId } from 'react';
import trustCommunity from '../../assets/trust-community.webp';
import { BottomNav } from '../../components/ui/BottomNav';
import { Card } from '../../components/ui/Card';
import { TopNav } from '../../components/ui/TopNav';
import { copy } from '../../content/copy';
import { guideContent } from '../../content/instructions';
import { GuestFooter } from '../guest/GuestFooter';
import { InstructionsContent } from './InstructionsContent';
import { LanguageToggle } from './LanguageToggle';
import { useGuideLanguage } from './useGuideLanguage';
import '../info/info.css';
import './instructions.css';

// /instructions: the guide as a normal reading page, everything open (no back arrow when sticky TopNav is present).
export function InstructionsPage() {
  const titleId = useId();
  const language = useGuideLanguage();

  return (
    <>
      <TopNav />
      <div className="info-page page-shell">
        <main className="guide-main">
          <div className="guide-topbar">
            <h1 className="info-card__title">{copy.instructions.title}</h1>
            <LanguageToggle />
          </div>
          <img className="info-card__image guide-banner" src={trustCommunity} alt="" decoding="async" />
          <Card className="guide-card" aria-labelledby={titleId}>
            <div className="guide" lang={language}>
              <InstructionsContent content={guideContent[language]} titleId={titleId} groupsOpen />
            </div>
          </Card>
        </main>
        <GuestFooter />
      </div>
      <BottomNav />
    </>
  );
}
