// ==============================================================================
// Script: scripts/generate-icons.mjs
// Project: The 250 Challenge (Al Athariya Educational Trust)
// ==============================================================================
// Generates the app icon set and the favicon from assets/brand/logo.webp (never modified).
// The app icons carry a diagonal "250" ribbon, top-left, on a white ground: white digits on #D32F2F
// (decisions item 47).
//
//   public/icons/icon-192.png, icon-512.png     purpose "any": white rounded square, transparent
//                                               outside, ribbon running into the corner
//   public/icons/icon-maskable-192.png, -512    purpose "maskable": white to the edges; the band runs off
//                                               the top and left edges, so a launcher mask cuts it flush;
//                                               "250" and the logo are inside the 80% safe circle
//   public/apple-touch-icon.png                 180x180 opaque white; the band runs off the top and left
//                                               edges, "250" stays clear of the rounded corner
//   public/favicon.png                          32x32 opaque white, logo only, NO ribbon
//
// The digits are drawn as shapes, not with a font, so the files are the same on every machine.
// After drawing, checks run (non-zero exit on failure): the digits keep a contrast of at least 4.5:1 on the
// ribbon and the ribbon covers no logo pixel. Maskable: the band reaches the top and left edges, no digit or logo
// pixel leaves the safe circle, opaque. Apple: the band reaches the top and left edges, no digit pixel is in the
// corner square that iOS rounds off, opaque. The favicon keeps its size and placement.
//
// Usage: npm run icons               writes into public/
//        npm run icons -- --preview  writes into screenshots/icons/ (git-ignored) with a contact sheet;
//                                    public/ is not touched
// ==============================================================================

import sharp from 'sharp';
import { existsSync, statSync } from 'node:fs';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SRC = path.join(root, 'assets', 'brand', 'logo.webp');
const PREVIEW = process.argv.includes('--preview');
const OUT_DIR = PREVIEW ? path.join(root, 'screenshots', 'icons') : path.join(root, 'public');
const ICONS_DIR = path.join(OUT_DIR, 'icons');

const RIBBON = { band: '#D32F2F', text: '#FFFFFF' };
const MIN_DIGIT_CONTRAST = 4.5; // white on #D32F2F is 4.98:1
const WHITE = { r: 255, g: 255, b: 255 };
const TRANSPARENT = { r: 0, g: 0, b: 0, alpha: 0 };
const SAFE_RADIUS = 0.4; // maskable safe circle: diameter = 80% of the canvas
const IOS_CORNER = 0.2237; // corner radius of the iOS mask

// All lengths are fractions of the icon's side. The ribbon is a band across the top-left corner, between the
// lines x + y = from and x + y = to; it runs off the top and left edges.
const LAYOUTS = {
  any: {
    cornerRadius: 0.18,
    logo: { height: 0.8, cx: 0.558, cy: 0.52 },
    ribbon: { from: 0.3, to: 0.58, digitHeight: 0.145 },
  },
  maskable: {
    cornerRadius: 0,
    logo: { height: 0.59, cx: 0.588, cy: 0.552 },
    // further from the corner than "any", so that "250" is inside the safe circle
    ribbon: { from: 0.46, to: 0.7, digitHeight: 0.12 },
  },
  apple: {
    cornerRadius: 0,
    logo: { height: 0.76, cx: 0.556, cy: 0.53 },
    // far enough out that "250" is clear of the rounded corner, short of the logo
    ribbon: { from: 0.425, to: 0.665, digitHeight: 0.125 },
  },
};

const ICONS = [
  { file: 'icons/icon-192.png', size: 192, layout: 'any' },
  { file: 'icons/icon-512.png', size: 512, layout: 'any' },
  { file: 'icons/icon-maskable-192.png', size: 192, layout: 'maskable' },
  { file: 'icons/icon-maskable-512.png', size: 512, layout: 'maskable' },
  { file: 'apple-touch-icon.png', size: 180, layout: 'apple' },
];

if (!existsSync(SRC)) {
  console.error(`ERROR: source logo not found: ${path.relative(root, SRC)}`);
  process.exit(1);
}

await mkdir(ICONS_DIR, { recursive: true });

const relative = (file) => path.relative(root, file).replaceAll('\\', '/');
const svg = (width, height, body) =>
  Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="${width}" height="${height}">${body}</svg>`);
const canvas = (width, height, background = TRANSPARENT, channels = 4) => sharp({ create: { width, height, channels, background } });
const rawRgba = async (input) => {
  const { data, info } = await sharp(input).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
  return { data, width: info.width, height: info.height };
};

// Bounding box of all pixels with alpha > 0 (input: file path or image buffer).
async function alphaBBox(input) {
  const { data, width, height } = await rawRgba(input);
  let minX = width;
  let minY = height;
  let maxX = -1;
  let maxY = -1;
  for (let y = 0; y < height; y++) {
    for (let x = 0; x < width; x++) {
      if (data[(y * width + x) * 4 + 3] > 0) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  return { left: minX, top: minY, width: maxX - minX + 1, height: maxY - minY + 1 };
}

const sourceBox = await alphaBBox(SRC);
const croppedLogo = await sharp(SRC).extract(sourceBox).png().toBuffer();

// The logo alone on a transparent square of the icon's size.
async function logoLayer(size, { height, cx, cy }) {
  const logo = await sharp(croppedLogo)
    .resize({ height: Math.round(size * height), kernel: 'lanczos3' })
    .ensureAlpha()
    .png()
    .toBuffer();
  const meta = await sharp(logo).metadata();
  const left = Math.round(size * cx - meta.width / 2);
  const top = Math.round(size * cy - meta.height / 2);
  return canvas(size, size).composite([{ input: logo, left, top }]).png().toBuffer();
}

// "250" as strokes on a 208 x 100 grid, centred on (0, 0) and scaled to the given height.
function digits(heightPx) {
  const two = 'M10 29 C10 17 19 10 31 10 C43 10 51 18 51 29 C51 38 46 45 38 53 L12 90 L58 90';
  const five = 'M54 10 L17 10 L13 49 C19 43 26 41 32 41 C45 41 53 51 53 65 C53 80 43 90 30 90 C21 90 14 87 9 81';
  return (
    `<g transform="scale(${heightPx / 100}) translate(-104 -50)" fill="none" stroke="${RIBBON.text}" stroke-width="20" stroke-linejoin="miter">` +
    `<path d="${two}"/>` +
    `<path transform="translate(74 0)" d="${five}"/>` +
    `<ellipse cx="178" cy="50" rx="20" ry="40"/>` +
    `</g>`
  );
}

// The ribbon alone on a transparent square of the icon's size; band and digits can be drawn separately.
function ribbonSvg(size, { cornerRadius, ribbon }, { band = true, text = true } = {}) {
  const px = (value) => value * size;
  const from = px(ribbon.from);
  const to = px(ribbon.to);
  const middle = (from + to) / 4;
  return svg(
    size,
    size,
    `<defs><clipPath id="tile"><rect width="${size}" height="${size}" rx="${px(cornerRadius)}"/></clipPath></defs>` +
      (band ? `<g clip-path="url(#tile)"><polygon points="0,${from} ${from},0 ${to},0 0,${to}" fill="${RIBBON.band}"/></g>` : '') +
      (text ? `<g transform="translate(${middle} ${middle}) rotate(-45)">${digits(px(ribbon.digitHeight))}</g>` : ''),
  );
}

const failures = [];

// WCAG contrast ratio of two #rrggbb colours.
function contrast(a, b) {
  const luminance = (hex) => {
    const [r, g, bl] = [1, 3, 5].map((i) => {
      const c = parseInt(hex.slice(i, i + 2), 16) / 255;
      return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4;
    });
    return 0.2126 * r + 0.7152 * g + 0.0722 * bl;
  };
  const [high, low] = [luminance(a), luminance(b)].sort((x, y) => y - x);
  return (high + 0.05) / (low + 0.05);
}

async function writeAppIcon({ file, size, layout: name }) {
  const layout = LAYOUTS[name];
  const out = path.join(OUT_DIR, file);
  const logo = await logoLayer(size, layout.logo);
  const ribbon = await sharp(ribbonSvg(size, layout)).png().toBuffer();
  const layers = [
    { input: logo, left: 0, top: 0 },
    { input: ribbon, left: 0, top: 0 },
  ];
  if (name === 'any') {
    const tile = svg(size, size, `<rect width="${size}" height="${size}" rx="${layout.cornerRadius * size}" fill="#ffffff"/>`);
    await canvas(size, size)
      .composite([{ input: tile, left: 0, top: 0 }, ...layers])
      .png()
      .toFile(out);
  } else {
    await canvas(size, size, WHITE, 3).composite(layers).removeAlpha().png().toFile(out);
  }

  // ---- checks -------------------------------------------------------------------
  const logoRaw = await rawRgba(logo);
  const ribbonRaw = await rawRgba(ribbon);
  let covered = 0;
  for (let i = 3; i < logoRaw.data.length; i += 4) if (logoRaw.data[i] > 16 && ribbonRaw.data[i] > 16) covered++;
  if (covered > 0) failures.push(`${file}: the ribbon covers ${covered} logo pixels`);

  const meta = await sharp(out).metadata();
  if (meta.width !== size || meta.height !== size) failures.push(`${file}: ${meta.width}x${meta.height}, expected ${size}`);
  if (name === 'any') {
    const { data } = await rawRgba(out);
    if (data[data.length - 1] !== 0) failures.push(`${file}: the corner outside the rounded square is not transparent`);
  } else if (meta.hasAlpha) {
    failures.push(`${file}: must be opaque`);
  }
  const report = [`logo pixels under ribbon=${covered}`];
  if (name !== 'any') {
    // the band must run off the top and the left edge
    const { data } = await rawRgba(out);
    const [red, green, blue] = [1, 3, 5].map((i) => parseInt(RIBBON.band.slice(i, i + 2), 16));
    const isBand = (x, y) => {
      const p = (y * size + x) * 4;
      return Math.abs(data[p] - red) <= 3 && Math.abs(data[p + 1] - green) <= 3 && Math.abs(data[p + 2] - blue) <= 3;
    };
    const along = Array.from({ length: size }, (_, i) => i);
    const top = along.filter((x) => isBand(x, 0)).length;
    const left = along.filter((y) => isBand(0, y)).length;
    if (top === 0 || left === 0) failures.push(`${file}: the ribbon does not reach the top and left edges (${top}, ${left})`);
    report.push(`band on top edge=${top}px left edge=${left}px`);

    const textRaw = await rawRgba(await sharp(ribbonSvg(size, layout, { band: false })).png().toBuffer());
    const count = (raw, test) => {
      let n = 0;
      for (let y = 0; y < size; y++) {
        for (let x = 0; x < size; x++) if (raw.data[(y * size + x) * 4 + 3] > 16 && test(x + 0.5, y + 0.5)) n++;
      }
      return n;
    };
    if (count(textRaw, () => true) === 0) failures.push(`${file}: no digit pixels found`);
    if (name === 'maskable') {
      const outside = (x, y) => Math.hypot(x - size / 2, y - size / 2) > SAFE_RADIUS * size;
      const text = count(textRaw, outside);
      const mark = count(logoRaw, outside);
      if (text > 0 || mark > 0) failures.push(`${file}: outside the safe circle: ${text} digit and ${mark} logo pixels`);
      report.push(`outside safe circle: digits=${text} logo=${mark}`);
    } else {
      const text = count(textRaw, (x, y) => x < IOS_CORNER * size && y < IOS_CORNER * size);
      if (text > 0) failures.push(`${file}: ${text} digit pixels in the rounded-corner area`);
      report.push(`digits in corner area=${text}`);
    }
  }
  console.log(`  ${relative(out)}  ${meta.width}x${meta.height}  alpha=${meta.hasAlpha}  ${statSync(out).size} bytes  ${report.join('  ')}`);
}

// Favicon: the logo only, cropped to its ink, 90% of the canvas height on opaque white.
async function writeFavicon(file, size, heightRatio) {
  const logo = await sharp(croppedLogo)
    .resize({ height: Math.round(size * heightRatio), kernel: 'lanczos3' })
    .ensureAlpha()
    .png()
    .toBuffer();
  const meta = await sharp(logo).metadata();
  await canvas(size, size, WHITE, 3)
    .composite([{ input: logo, left: Math.round((size - meta.width) / 2), top: Math.round((size - meta.height) / 2) }])
    .removeAlpha()
    .png()
    .toFile(file);

  const out = await sharp(file).toColourspace('srgb').raw().toBuffer({ resolveWithObject: true });
  let minY = size;
  let maxY = -1;
  for (let y = 0; y < size; y++) {
    for (let x = 0; x < size; x++) {
      const p = (y * size + x) * out.info.channels;
      if (Math.min(out.data[p], out.data[p + 1], out.data[p + 2]) < 250) {
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  const ratio = (maxY - minY + 1) / size;
  if (ratio < 0.85 || ratio > 0.92 || out.info.channels !== 3) failures.push(`favicon: logo height ratio ${ratio.toFixed(3)}`);
  console.log(`  ${relative(file)}  ${size}x${size}  logo height ratio=${ratio.toFixed(3)}`);
}

// ---- Contact sheet (preview only) -------------------------------------------------
const SHAPES = [
  ['square', (n) => `<rect width="${n}" height="${n}"/>`],
  ['rounded', (n) => `<rect width="${n}" height="${n}" rx="${n * 0.3}"/>`],
  [
    'squircle',
    (n) => {
      const r = n / 2;
      const points = Array.from({ length: 180 }, (_, i) => {
        const a = (i / 180) * Math.PI * 2;
        const c = Math.cos(a);
        const s = Math.sin(a);
        return `${r + r * Math.sign(c) * Math.sqrt(Math.abs(c))},${r + r * Math.sign(s) * Math.sqrt(Math.abs(s))}`;
      });
      return `<polygon points="${points.join(' ')}"/>`;
    },
  ],
  ['iOS', (n) => `<rect width="${n}" height="${n}" rx="${n * 0.2237}"/>`],
  ['circle', (n) => `<circle cx="${n / 2}" cy="${n / 2}" r="${n / 2}"/>`],
];

// crop 0.8: what a launcher shows of a maskable icon in the worst case (the central 80%)
async function shaped(file, side, shape, crop) {
  const meta = await sharp(file).metadata();
  const keep = Math.round(meta.width * crop);
  const offset = Math.round((meta.width - keep) / 2);
  const image = await sharp(file)
    .extract({ left: offset, top: offset, width: keep, height: keep })
    .resize(side, side, { kernel: 'lanczos3' })
    .ensureAlpha()
    .png()
    .toBuffer();
  return sharp(image)
    .composite([{ input: svg(side, side, shape(side)), blend: 'dest-in' }])
    .png()
    .toBuffer();
}

async function writeContactSheet(file) {
  const rows = [
    ['"any" icon', 'icons/icon-192.png', 1],
    ['"maskable" (launcher cut)', 'icons/icon-maskable-192.png', 0.8],
    ['apple-touch (iPhone)', 'apple-touch-icon.png', 1],
  ];
  const labelWidth = 210;
  const cell = 216;
  const headings = ['whole file', ...SHAPES.map(([name]) => name), '96 px', '48 px'];
  const width = labelWidth + cell * 6 + 232 + 136 + 24;
  const themeHeight = 56 + cell * rows.length;
  const layers = [];
  const text = (value, x, y, colour, size = 17) =>
    `<text x="${x}" y="${y}" font-family="Segoe UI, Arial, sans-serif" font-size="${size}" fill="${colour}">${value.replaceAll('"', '&quot;')}</text>`;

  for (const [index, [background, ink]] of [['#eef1ef', '#1b1f1d'], ['#14171a', '#e8ecea']].entries()) {
    const top = index * themeHeight;
    let labels = `<rect width="${width}" height="${themeHeight}" fill="${background}"/>`;
    const columnX = (i) => (i < 6 ? labelWidth + cell * i : i === 6 ? labelWidth + cell * 6 : labelWidth + cell * 6 + 232);
    headings.forEach((heading, i) => (labels += text(heading, columnX(i), 36, ink)));
    rows.forEach(([label], r) => (labels += text(label, 16, 56 + cell * r + 102, ink, 15)));
    layers.push({ input: svg(width, themeHeight, labels), left: 0, top });

    for (const [r, [, name, crop]] of rows.entries()) {
      const source = path.join(OUT_DIR, name);
      const y = top + 56 + cell * r;
      const whole = await sharp(source).resize(192, 192).ensureAlpha().png().toBuffer();
      layers.push({ input: whole, left: columnX(0), top: y });
      if (crop < 1) {
        const ring = svg(192, 192, `<circle cx="96" cy="96" r="${192 * SAFE_RADIUS}" fill="none" stroke="#0a7cff" stroke-width="1.5" stroke-dasharray="6 4"/>`);
        layers.push({ input: ring, left: columnX(0), top: y });
      }
      for (const [s, [, shape]] of SHAPES.entries()) {
        layers.push({ input: await shaped(source, 192, shape, crop), left: columnX(s + 1), top: y });
      }
      // small sizes, as a rounded square and as a circle
      for (const [column, side] of [[6, 96], [7, 48]]) {
        for (const [k, shape] of [SHAPES[1][1], SHAPES[4][1]].entries()) {
          layers.push({ input: await shaped(source, side, shape, crop), left: columnX(column) + k * (side + 16), top: y + 48 });
        }
      }
    }
  }
  await canvas(width, themeHeight * 2, WHITE, 3).composite(layers).png().toFile(file);
  console.log(`Contact sheet: ${relative(file)}`);
}

// ---- Generate -------------------------------------------------------------------
console.log(PREVIEW ? 'Preview (public/ is not touched):' : 'Generated files:');
const digitContrast = contrast(RIBBON.text, RIBBON.band);
console.log(`  digits ${RIBBON.text} on ribbon ${RIBBON.band}: ${digitContrast.toFixed(2)}:1`);
if (digitContrast < MIN_DIGIT_CONTRAST) failures.push(`digit contrast ${digitContrast.toFixed(2)}:1 is below ${MIN_DIGIT_CONTRAST}:1`);
for (const icon of ICONS) await writeAppIcon(icon);
if (PREVIEW) await writeContactSheet(path.join(OUT_DIR, 'contact-sheet.png'));
else await writeFavicon(path.join(OUT_DIR, 'favicon.png'), 32, 0.9);

if (failures.length > 0) {
  console.error(`FAIL: icon checks did not pass.\n  ${failures.join('\n  ')}`);
  process.exit(1);
}
console.log('OK: icon checks passed.');
