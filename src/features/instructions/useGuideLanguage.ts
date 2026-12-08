import { useSyncExternalStore } from 'react';
import { DEFAULT_LANGUAGE } from '../../lib/instructions';
import { instructionsStore } from './instructionsStore';

export function useGuideLanguage() {
  return useSyncExternalStore(instructionsStore.subscribe, instructionsStore.getLanguage, () => DEFAULT_LANGUAGE);
}
