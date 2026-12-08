// What the "Instructions" guide remembers on this device (decisions item 50): the chosen language and that the guide
// was closed. Pure, except for the storage it is given.

export type GuideLanguage = 'en' | 'ml';

export const DEFAULT_LANGUAGE: GuideLanguage = 'ml';
export const LANGUAGE_KEY = 'instructions_lang';
// bump the version to show the first-visit popup to everyone again
export const SEEN_VERSION = 1;
export const SEEN_KEY = `instructions_seen_v${SEEN_VERSION}`;

// localStorage can throw (private mode, blocked storage), also on just reaching it: hence the getter.
export type StorageGetter = () => Pick<Storage, 'getItem' | 'setItem'>;

function read(storage: StorageGetter, key: string): string | null {
  try {
    return storage().getItem(key);
  } catch {
    return null;
  }
}

function write(storage: StorageGetter, key: string, value: string): void {
  try {
    storage().setItem(key, value);
  } catch {
    // the caller keeps the value in memory for this visit
  }
}

// A missing, unreadable or unknown value is the default.
export function readLanguage(storage: StorageGetter): GuideLanguage {
  const stored = read(storage, LANGUAGE_KEY);
  return stored === 'en' || stored === 'ml' ? stored : DEFAULT_LANGUAGE;
}

export function writeLanguage(storage: StorageGetter, language: GuideLanguage): void {
  write(storage, LANGUAGE_KEY, language);
}

export function readSeen(storage: StorageGetter): boolean {
  return read(storage, SEEN_KEY) === '1';
}

export function writeSeen(storage: StorageGetter): void {
  write(storage, SEEN_KEY, '1');
}
