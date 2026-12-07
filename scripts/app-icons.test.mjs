// The icon files that the app points at exist, have the stated size, and are opaque where they must be.
// The drawing itself is checked by scripts/generate-icons.mjs (decisions item 47).
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

const file = (relative) => new URL(`../${relative}`, import.meta.url);
const text = (relative) => readFileSync(file(relative), 'utf8');

// width, height and colour type from the PNG header (2 = no alpha, 6 = with alpha)
function png(relative) {
  const data = readFileSync(file(relative));
  expect(data.subarray(1, 4).toString('ascii')).toBe('PNG');
  return { width: data.readUInt32BE(16), height: data.readUInt32BE(20), colourType: data[25] };
}

const manifestIcons = [...text('vite.config.ts').matchAll(/\{ src: '([^']+)', sizes: '(\d+)x(\d+)', type: 'image\/png', purpose: '(\w+)' \}/g)].map(
  ([, src, width, height, purpose]) => ({ src, width: Number(width), height: Number(height), purpose }),
);

describe('app icons', () => {
  it('lists 192 and 512 for both purposes in the manifest', () => {
    expect(manifestIcons.map((icon) => `${icon.purpose} ${icon.width}`).sort()).toEqual(['any 192', 'any 512', 'maskable 192', 'maskable 512']);
  });

  it('has every manifest icon at its stated size, the maskable ones without transparency', () => {
    for (const icon of manifestIcons) {
      const found = png(`public${icon.src}`);
      expect([found.width, found.height], icon.src).toEqual([icon.width, icon.height]);
      expect(found.colourType, icon.src).toBe(icon.purpose === 'maskable' ? 2 : 6);
    }
  });

  it('has an opaque 180 px apple-touch icon, linked from the page', () => {
    expect(text('index.html')).toContain('href="/apple-touch-icon.png"');
    expect(png('public/apple-touch-icon.png')).toEqual({ width: 180, height: 180, colourType: 2 });
  });

  it('keeps the favicon small and opaque', () => {
    expect(png('public/favicon.png')).toEqual({ width: 32, height: 32, colourType: 2 });
  });
});

describe('installed app name (decisions item 49)', () => {
  it('is The 250 Challenge, shortened to 250 Challenge under the icon, also on iOS', () => {
    const config = text('vite.config.ts');
    expect(config).toMatch(/\bname: 'The 250 Challenge',/);
    expect(config).toMatch(/\bshort_name: '250 Challenge',/);
    expect(text('index.html')).toContain('<meta name="apple-mobile-web-app-title" content="250 Challenge" />');
  });

  it('titles the page with the programme and the Trust, and keeps the description', () => {
    const page = text('index.html');
    expect(page).toContain('<title>The 250 Challenge | Al Athariya Educational Trust</title>');
    expect(page).toContain('<meta name="description" content="Al Athariya Educational Trust: The 250 Challenge" />');
  });
});
