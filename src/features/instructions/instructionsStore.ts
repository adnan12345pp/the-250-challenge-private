// The guide's language and "seen" flag, held in memory as well: if storage does not work, the choice still lasts for
// the visit.
import { readLanguage, readSeen, writeLanguage, writeSeen, type GuideLanguage, type StorageGetter } from '../../lib/instructions';

export interface InstructionsStore {
  getLanguage: () => GuideLanguage;
  setLanguage: (language: GuideLanguage) => void;
  subscribe: (listener: () => void) => () => void;
  hasSeen: () => boolean;
  markSeen: () => void;
}

export function createInstructionsStore(storage: StorageGetter): InstructionsStore {
  let language: GuideLanguage | null = null;
  let seen = false;
  const listeners = new Set<() => void>();

  return {
    getLanguage: () => (language ??= readLanguage(storage)),
    setLanguage(next) {
      language = next;
      writeLanguage(storage, next);
      for (const listener of listeners) listener();
    },
    subscribe(listener) {
      listeners.add(listener);
      return () => listeners.delete(listener);
    },
    hasSeen: () => seen || readSeen(storage),
    markSeen() {
      seen = true;
      writeSeen(storage);
    },
  };
}

export const instructionsStore = createInstructionsStore(() => window.localStorage);
