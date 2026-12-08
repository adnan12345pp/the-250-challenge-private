import { copy } from '../../content/copy';
import { guideLanguages } from '../../content/instructions';
import { instructionsStore } from './instructionsStore';
import { useGuideLanguage } from './useGuideLanguage';
import './instructions.css';

// "English | മലയാളം": both always visible, the chosen one pressed.
export function LanguageToggle() {
  const chosen = useGuideLanguage();
  return (
    <div className="guide-lang" role="group" aria-label={copy.instructions.languageLabel}>
      {guideLanguages.map((language) => (
        <button
          key={language.id}
          type="button"
          lang={language.id}
          className="guide-lang__button"
          aria-pressed={chosen === language.id}
          onClick={() => instructionsStore.setLanguage(language.id)}
        >
          {language.label}
        </button>
      ))}
    </div>
  );
}
