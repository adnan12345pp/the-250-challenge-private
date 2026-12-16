import { useId } from 'react';
import { useLocation } from 'react-router';
import { BackButton } from '../../components/ui/BackButton';
import { BottomNav } from '../../components/ui/BottomNav';
import { Card } from '../../components/ui/Card';
import { copy } from '../../content/copy';
import { guideContent } from '../../content/instructions';
import { useHomePath } from '../auth/useHomePath';
import { GuestFooter } from '../guest/GuestFooter';
import { instructionsBack } from './back';
import { InstructionsContent } from './InstructionsContent';
import { LanguageToggle } from './LanguageToggle';
import { useGuideLanguage } from './useGuideLanguage';
import '../info/info.css';
import './instructions.css';

// /instructions: the guide as a normal reading page, everything open.
export function InstructionsPage() {
  const titleId = useId();
  const language = useGuideLanguage();
  const home = useHomePath();
  const location = useLocation();
  const { to: back, label: backLabel } = instructionsBack(location.state, home);

  return (
    <>
      <div className="info-page page-shell">
      <header className="page-header">
        <BackButton to={back} label={backLabel} />
        <h1 className="page-header__title">{copy.instructions.title}</h1>
      </header>

      <main>
        <LanguageToggle />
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
