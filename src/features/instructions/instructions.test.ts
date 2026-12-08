import { describe, expect, it } from 'vitest';
import router from '../../app/router.tsx?raw';
import { copy } from '../../content/copy';
import { guideContent, guideLanguages } from '../../content/instructions';
import {
  DEFAULT_LANGUAGE,
  LANGUAGE_KEY,
  SEEN_KEY,
  readLanguage,
  readSeen,
  writeLanguage,
  writeSeen,
  type StorageGetter,
} from '../../lib/instructions';
import { splitAtPhone } from '../../lib/officePhones';
import { instructionsBack } from './back';
import { createInstructionsStore } from './instructionsStore';
import profileLinks from '../settings/ProfileLinks.tsx?raw';
import content from './InstructionsContent.tsx?raw';
import page from './InstructionsPage.tsx?raw';

function memoryStorage(initial: Record<string, string> = {}) {
  const data = new Map(Object.entries(initial));
  const getter: StorageGetter = () => ({
    getItem: (key: string) => data.get(key) ?? null,
    setItem: (key: string, value: string) => void data.set(key, value),
  });
  return { data, getter };
}

const blocked: StorageGetter = () => {
  throw new Error('blocked');
};
const failing: StorageGetter = () => ({
  getItem: () => {
    throw new Error('read');
  },
  setItem: () => {
    throw new Error('quota');
  },
});

describe('the language of the guide', () => {
  it('is Malayalam until another one is chosen', () => {
    expect(DEFAULT_LANGUAGE).toBe('ml');
    expect(readLanguage(memoryStorage().getter)).toBe('ml');
  });

  it('is saved and read back', () => {
    const { data, getter } = memoryStorage();
    writeLanguage(getter, 'en');
    expect(data.get(LANGUAGE_KEY)).toBe('en');
    expect(readLanguage(getter)).toBe('en');
    writeLanguage(getter, 'ml');
    expect(readLanguage(getter)).toBe('ml');
  });

  it('ignores a stored value that is not a language, and survives storage that throws', () => {
    for (const value of ['', 'EN', 'fr', '1', 'null']) {
      expect(readLanguage(memoryStorage({ [LANGUAGE_KEY]: value }).getter), value).toBe('ml');
    }
    for (const storage of [blocked, failing]) {
      expect(readLanguage(storage)).toBe('ml');
      expect(() => writeLanguage(storage, 'en')).not.toThrow();
    }
  });

  it('is kept in memory for the visit when storage does not work, and tells the screens', () => {
    for (const storage of [blocked, failing]) {
      const store = createInstructionsStore(storage);
      let told = 0;
      const unsubscribe = store.subscribe(() => (told += 1));
      expect(store.getLanguage()).toBe('ml');
      store.setLanguage('en');
      expect(store.getLanguage()).toBe('en');
      expect(told).toBe(1);
      unsubscribe();
      store.setLanguage('ml');
      expect(told).toBe(1);
    }
  });
});

describe('the "seen" flag', () => {
  it('has a versioned key, is unset at first and set by writing', () => {
    expect(SEEN_KEY).toBe('instructions_seen_v1');
    const { data, getter } = memoryStorage();
    expect(readSeen(getter)).toBe(false);
    writeSeen(getter);
    expect(data.get(SEEN_KEY)).toBe('1');
    expect(readSeen(getter)).toBe(true);
  });

  it('does not count another version or a garbage value', () => {
    expect(readSeen(memoryStorage({ instructions_seen_v0: '1', instructions_seen: '1' }).getter)).toBe(false);
    for (const value of ['', '0', 'true', 'yes']) expect(readSeen(memoryStorage({ [SEEN_KEY]: value }).getter), value).toBe(false);
  });

  it('is remembered for the visit when storage does not work', () => {
    for (const storage of [blocked, failing]) {
      const store = createInstructionsStore(storage);
      expect(store.hasSeen()).toBe(false);
      expect(() => store.markSeen()).not.toThrow();
      expect(store.hasSeen()).toBe(true);
    }
  });
});

// every text of one language, with where it sits ("donors.monthly.steps.login")
function leaves(value: unknown, path = ''): [string, string][] {
  if (typeof value === 'string') return [[path, value]];
  return Object.entries(value as Record<string, unknown>).flatMap(([key, child]) => leaves(child, path ? `${path}.${key}` : key));
}
const en = leaves(guideContent.en);
const ml = leaves(guideContent.ml);
const paths = (list: [string, string][]) => list.map(([path]) => path);

describe('the text of the guide', () => {
  it('has the same parts in the same order in both languages', () => {
    expect(paths(ml)).toEqual(paths(en));
    const count = (prefix: string) => paths(en).filter((path) => path.startsWith(prefix)).length;
    expect(count('guest.steps.')).toBe(4);
    expect(count('donors.account.steps.')).toBe(2);
    expect(count('donors.monthly.steps.')).toBe(7);
    expect(count('donors.members.steps.')).toBe(10); // seven steps, one of them ("stop") a sentence and three points
  });

  it('has no empty text, and every Malayalam text is in Malayalam script', () => {
    for (const [path, text] of [...en, ...ml]) expect(text.trim(), path).not.toBe('');
    for (const [path, text] of ml) expect(text, path).toMatch(/[ഀ-ൿ]/);
    expect(guideLanguages.map((language) => language.label)).toEqual(['English', 'മലയാളം']);
  });

  it('has {phone} in the log-in step and the footer of both languages, and no other placeholder', () => {
    for (const list of [en, ml]) {
      expect(list.filter(([, text]) => splitAtPhone(text).length > 1).map(([path]) => path)).toEqual(['donors.monthly.steps.login', 'footer']);
      for (const [path, text] of list) {
        for (const part of splitAtPhone(text)) expect(part, path).not.toMatch(/\{\w*\}/);
      }
    }
  });

  it('keeps the banned wording out', () => {
    const banned = new RegExp(['waq' + 'f', '80' + 'G', 'ba' + 'nk', 'Pha' + 'se', 'Coh' + 'ort', 'auto' + 'mated', 'deduc' + 'tion', 'rece' + 'ipt', 'ബാങ്ക്'].join('|'), 'i');
    for (const [path, text] of [...en, ...ml]) expect(text, path).not.toMatch(banned);
  });

  it('quotes only labels that exist on the screens, so a renamed button fails here', () => {
    const labels = new Set(leaves(copy).map(([, text]) => text));
    // an example of what to type, taken from the placeholder of the C/o field
    expect(copy.auth.signup.careOfPlaceholder).toContain('Muhammed (Father)');
    labels.add('Muhammed (Father)');
    for (const [path, text] of [...en, ...ml]) {
      const quoted = [...text.matchAll(/"([^"]*)"/g)].map((match) => match[1] ?? '');
      expect((text.match(/"/g)?.length ?? 0) % 2, path).toBe(0);
      for (const label of quoted) expect(labels.has(label), `${path}: "${label}"`).toBe(true);
    }
  });
});

describe('the /instructions page', () => {
  it('is a public route', () => {
    expect(router).toContain("{ path: '/instructions', element: <InstructionsPage /> },");
  });

  it('goes back to Settings when opened from there, otherwise home', () => {
    expect(instructionsBack({ from: 'settings' }, '/dashboard')).toEqual({ to: '/settings', label: 'Back to settings' });
    for (const state of [null, undefined, 'settings', { from: 'elsewhere' }, {}]) {
      expect(instructionsBack(state, '/home')).toEqual({ to: '/home', label: 'Back to home' });
    }
  });

  it('shows the shared guide with its language set and every group open', () => {
    expect(page).toContain('<div className="guide" lang={language}>');
    expect(page).toContain('<InstructionsContent content={guideContent[language]} titleId={titleId} groupsOpen />');
    expect(page).toContain('<LanguageToggle />');
  });

  it('gives every group a chevron and the "tap to open" hint', () => {
    expect(content.match(/<Group heading=/g)?.length).toBe(3);
    expect(content.match(/hint=\{content\.openHint\}/g)?.length).toBe(3);
    expect(content).toContain('<ChevronDownIcon />');
    expect([guideContent.en.openHint, guideContent.ml.openHint]).toEqual(['Tap to open', 'തുറക്കാൻ അമർത്തുക']);
  });

  it('has a row in donor Settings that opens it and remembers where it came from', () => {
    expect(profileLinks).toContain(`<Link className="settings-row" to="/instructions" state={{ from: 'settings' }}>`);
    expect([copy.instructions.title, copy.instructions.rowSub]).toEqual(['Instructions', 'How to use the app']);
  });

  it('is explained on the privacy page', () => {
    const text = copy.pages.privacy.sections.flatMap((section) => section.paragraphs).join('\n');
    expect(text).toContain('that you closed the instructions guide and which language you chose. This is not sent to us.');
  });
});
