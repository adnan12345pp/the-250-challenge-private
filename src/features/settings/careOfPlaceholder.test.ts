import { describe, expect, it } from 'vitest';
import { copy } from '../../content/copy';

// Every screen source under src/, read as text (there is no DOM test setup in this project).
const sources = import.meta.glob('../../**/*.tsx', { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

// The text of every <TextField ... /> element in a source file.
function textFields(source: string): string[] {
  return source.match(/<TextField\b[\s\S]*?\/>/g) ?? [];
}

// A C/o field is any TextField whose label is one of the two C/o labels.
const CARE_OF_LABEL = /label=\{copy\.(?:auth\.signup|profile)\.careOfLabel\}/;
const PLACEHOLDER = 'placeholder={copy.auth.signup.careOfPlaceholder}';

describe('every "Care of (C/o)" input has the same placeholder', () => {
  const careOfFields = Object.entries(sources).flatMap(([file, source]) =>
    textFields(source)
      .filter((field) => CARE_OF_LABEL.test(field))
      .map((field) => ({ file: file.replace(/^.*\/src\//, '').replace(/^(\.\.\/)+/, ''), field })),
  );

  it('finds all four C/o inputs (signup, complete registration, add member, edit profile)', () => {
    const files = careOfFields.map((entry) => entry.file.split('/').pop()).sort();
    expect(files).toEqual(['AddMember.tsx', 'CompleteRegistration.tsx', 'EditProfile.tsx', 'SignupPage.tsx']);
  });

  it.each(careOfFields.map((entry) => [entry.file, entry.field] as const))('%s passes the shared placeholder', (_file, field) => {
    expect(field).toContain(PLACEHOLDER);
  });

  it('uses the one copy key, with the agreed text', () => {
    expect(copy.auth.signup.careOfPlaceholder).toBe('e.g., Muhammed (Father)');
    // no screen invents its own C/o placeholder text
    for (const [file, source] of Object.entries(sources)) {
      expect(/placeholder="[^"]*Father[^"]*"/.test(source), file).toBe(false);
    }
  });
});
