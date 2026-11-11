// ==============================================================================
// Script: scripts/generate-icons.mjs
// Project: The 250 Challenge (Al Athariya Educational Trust)
// ==============================================================================
// Generates the PWA / favicon icon set from assets/brand/logo.webp (never modified).
//
//   public/icons/icon-192.png            192x192   transparent, logo ~84% of height
//   public/icons/icon-512.png            512x512   transparent, logo ~84% of height
//   public/icons/icon-maskable-512.png   512x512   opaque brand green, square canvas (no rounded
//                                        outer corners); white rounded tile (side 286 px, 55.9% of
//                                        the canvas) with the logo (height 256 px = 50% of the
//                                        canvas height) centered; tile and logo stay inside the
//                                        80% maskable safe circle
//   public/favicon.png                   32x32     opaque solid white (no alpha); logo cropped to its
//                                        alpha bounding box first, then scaled to 29 px high
//                                        (about 90% of 32) and centered
//   public/apple-touch-icon.png          180x180   opaque brand green, white rounded tile (144 px)
//                                        with the logo (112 px high) centered
//
// After writing, it prints dimensions / channels / alpha per file and runs a pixelwise check of
// the maskable icon against an expected composition (exits non-zero on failure).
//
// Usage: npm run icons
// Brand green #005D42 is approximate (sampled from the design mockups): verify.
// ==============================================================================

import sharp from 'sharp';
import { existsSync, statSync } from 'node:fs';
import { mkdir } from 'node:fs/promises';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const SRC = path.join(root, 'assets', 'brand', 'logo.webp');
const PUBLIC_DIR = path.join(root, 'public');
const ICONS_DIR = path.join(PUBLIC_DIR, 'icons');

const BRAND_GREEN = { r: 0x00, g: 0x5d, b: 0x42 }; // approximate, verify
const TRANSPARENT = { r: 0, g: 0, b: 0, alpha: 0 };
const TOLERANCE = 3; // max per-channel difference allowed in the maskable check

if (!existsSync(SRC)) {
  console.error(`ERROR: source logo not found: ${path.relative(root, SRC)}`);
  process.exit(1);
}

await mkdir(ICONS_DIR, { recursive: true });

// Square RGBA layer with the logo scaled to the given height (aspect kept, centered).
const logoLayer = (heightPx) =>
  sharp(SRC)
    .resize(heightPx, heightPx, { fit: 'contain', background: TRANSPARENT, kernel: 'lanczos3' })
    .ensureAlpha()
    .png()
    .toBuffer();

// White rounded-corner tile as an RGBA PNG.
const tileLayer = (side, radius) =>
  sharp(
    Buffer.from(
      `<svg xmlns="http://www.w3.org/2000/svg" width="${side}" height="${side}">` +
        `<rect width="${side}" height="${side}" rx="${radius}" ry="${radius}" fill="#ffffff"/></svg>`,
    ),
  )
    .ensureAlpha()
    .png()
    .toBuffer();

const results = [];

// Bounding box of all pixels with alpha > 0 (input: file path or image buffer).
async function alphaBBox(input) {
  const { data, info } = await sharp(input).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
  let minX = info.width;
  let minY = info.height;
  let maxX = -1;
  let maxY = -1;
  for (let y = 0; y < info.height; y++) {
    for (let x = 0; x < info.width; x++) {
      if (data[(y * info.width + x) * 4 + 3] > 0) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  return { left: minX, top: minY, width: maxX - minX + 1, height: maxY - minY + 1 };
}

// Favicon: crop the logo to its alpha bounding box, scale to heightRatio of the canvas height,
// center on an opaque white square (no alpha in the output).
async function writeFavicon(file, size, heightRatio) {
  const srcMeta = await sharp(SRC).metadata();
  const before = await alphaBBox(SRC);
  const cropped = await sharp(SRC).extract(before).png().toBuffer();
  const after = await alphaBBox(cropped);
  const targetHeight = Math.round(size * heightRatio);
  const logo = await sharp(cropped)
    .resize({ height: targetHeight, kernel: 'lanczos3' })
    .ensureAlpha()
    .png()
    .toBuffer();
  const logoMeta = await sharp(logo).metadata();
  const left = Math.round((size - logoMeta.width) / 2);
  const top = Math.round((size - logoMeta.height) / 2);
  await sharp({ create: { width: size, height: size, channels: 3, background: { r: 255, g: 255, b: 255 } } })
    .composite([{ input: logo, left, top }])
    .removeAlpha()
    .png()
    .toFile(file);
  results.push(file);
  return {
    srcWidth: srcMeta.width,
    srcHeight: srcMeta.height,
    before,
    after,
    placed: { left, top, width: logoMeta.width, height: logoMeta.height },
  };
}

async function writeTransparentIcon(file, size, logoHeight) {
  const logo = await logoLayer(logoHeight);
  const left = Math.round((size - logoHeight) / 2);
  await sharp({ create: { width: size, height: size, channels: 4, background: TRANSPARENT } })
    .composite([{ input: logo, left, top: left }])
    .png()
    .toFile(file);
  results.push(file);
}

async function writeTileIcon(file, size, tileSide, tileRadius, logoHeight) {
  const tile = await tileLayer(tileSide, tileRadius);
  const logo = await logoLayer(logoHeight);
  const tileLeft = Math.round((size - tileSide) / 2);
  const logoLeft = Math.round((size - logoHeight) / 2);
  await sharp({ create: { width: size, height: size, channels: 3, background: BRAND_GREEN } })
    .composite([
      { input: tile, left: tileLeft, top: tileLeft },
      { input: logo, left: logoLeft, top: logoLeft },
    ])
    .removeAlpha()
    .png()
    .toFile(file);
  results.push(file);
  return { tile, logo, tileLeft, logoLeft, tileSide, logoHeight };
}

// ---- Generate -------------------------------------------------------------------
await writeTransparentIcon(path.join(ICONS_DIR, 'icon-192.png'), 192, Math.round(192 * 0.84));
await writeTransparentIcon(path.join(ICONS_DIR, 'icon-512.png'), 512, Math.round(512 * 0.84));
const FAVICON_FILE = path.join(PUBLIC_DIR, 'favicon.png');
const FAVICON_SIZE = 32;
const favicon = await writeFavicon(FAVICON_FILE, FAVICON_SIZE, 0.9);

const MASKABLE_FILE = path.join(ICONS_DIR, 'icon-maskable-512.png');
const MASKABLE_SIZE = 512;
const maskable = await writeTileIcon(
  MASKABLE_FILE,
  MASKABLE_SIZE,
  286, // tile side: 55.9% of the canvas (<= 56%)
  63, // corner radius about 22% of the tile
  256, // logo height: 50% of the canvas height
);

await writeTileIcon(path.join(PUBLIC_DIR, 'apple-touch-icon.png'), 180, 144, 32, 112);

// ---- Report dimensions / channels / alpha ---------------------------------------
console.log('Generated files:');
for (const file of results) {
  const meta = await sharp(file).metadata();
  const bytes = statSync(file).size;
  console.log(
    `  ${path.relative(root, file).replaceAll('\\', '/')}  ${meta.width}x${meta.height}  ` +
      `channels=${meta.channels}  alpha=${meta.hasAlpha}  ${bytes} bytes`,
  );
}

// ---- Maskable check: pixelwise diff against the expected composition ------------
// Expected = brand green, then the white tile (its alpha mask), then the logo (its alpha),
// blended in plain JS, independent of sharp's compositor.
async function rawRgba(buf) {
  const { data, info } = await sharp(buf).ensureAlpha().raw().toBuffer({ resolveWithObject: true });
  return { data, width: info.width, height: info.height };
}

const tileRaw = await rawRgba(maskable.tile);
const logoRaw = await rawRgba(maskable.logo);
const actual = await sharp(MASKABLE_FILE).removeAlpha().raw().toBuffer({ resolveWithObject: true });

const size = MASKABLE_SIZE;
const center = size / 2;
const safeRadius = 0.4 * size; // 80% safe circle: diameter = 80% of the canvas
const G = [BRAND_GREEN.r, BRAND_GREEN.g, BRAND_GREEN.b];

let insideCount = 0;
let insideMax = 0;
let insideBad = 0;
let outsideCount = 0;
let outsideMax = 0;
let outsideBad = 0;

for (let y = 0; y < size; y++) {
  for (let x = 0; x < size; x++) {
    const px = (y * size + x) * 3;
    const act = [actual.data[px], actual.data[px + 1], actual.data[px + 2]];
    const dx = x + 0.5 - center;
    const dy = y + 0.5 - center;
    const inside = Math.hypot(dx, dy) <= safeRadius;

    if (inside) {
      const exp = [...G];
      const tx = x - maskable.tileLeft;
      const ty = y - maskable.tileLeft;
      if (tx >= 0 && ty >= 0 && tx < tileRaw.width && ty < tileRaw.height) {
        const a = tileRaw.data[(ty * tileRaw.width + tx) * 4 + 3] / 255;
        for (let c = 0; c < 3; c++) exp[c] = exp[c] * (1 - a) + 255 * a;
      }
      const lx = x - maskable.logoLeft;
      const ly = y - maskable.logoLeft;
      if (lx >= 0 && ly >= 0 && lx < logoRaw.width && ly < logoRaw.height) {
        const li = (ly * logoRaw.width + lx) * 4;
        const a = logoRaw.data[li + 3] / 255;
        for (let c = 0; c < 3; c++) exp[c] = exp[c] * (1 - a) + logoRaw.data[li + c] * a;
      }
      let diff = 0;
      for (let c = 0; c < 3; c++) diff = Math.max(diff, Math.abs(act[c] - exp[c]));
      insideCount++;
      insideMax = Math.max(insideMax, diff);
      if (diff > TOLERANCE) insideBad++;
    } else {
      let diff = 0;
      for (let c = 0; c < 3; c++) diff = Math.max(diff, Math.abs(act[c] - G[c]));
      outsideCount++;
      outsideMax = Math.max(outsideMax, diff);
      if (diff > TOLERANCE) outsideBad++;
    }
  }
}

console.log('Maskable check (safe circle = 80% of canvas, tolerance <= ' + TOLERANCE + '):');
console.log(
  `  inside circle : ${insideCount} px, max diff vs expected composition = ${insideMax.toFixed(2)}, ` +
    `pixels above tolerance = ${insideBad}`,
);
console.log(
  `  outside circle: ${outsideCount} px, max diff vs brand green = ${outsideMax.toFixed(2)}, ` +
    `pixels above tolerance = ${outsideBad}`,
);

const opaque = async (file) => !(await sharp(file).metadata()).hasAlpha;
const maskableOpaque = await opaque(MASKABLE_FILE);
const appleOpaque = await opaque(path.join(PUBLIC_DIR, 'apple-touch-icon.png'));
console.log(`  maskable opaque (no alpha): ${maskableOpaque}; apple-touch opaque (no alpha): ${appleOpaque}`);

// ---- Favicon check: crop, placement, measured logo height on the final image ----
const fav = await sharp(FAVICON_FILE).toColourspace('srgb').raw().toBuffer({ resolveWithObject: true });
let fMinY = FAVICON_SIZE;
let fMaxY = -1;
let fMinX = FAVICON_SIZE;
let fMaxX = -1;
for (let y = 0; y < FAVICON_SIZE; y++) {
  for (let x = 0; x < FAVICON_SIZE; x++) {
    const p = (y * FAVICON_SIZE + x) * fav.info.channels;
    // ink = any pixel that is not (near) white
    if (Math.min(fav.data[p], fav.data[p + 1], fav.data[p + 2]) < 250) {
      if (y < fMinY) fMinY = y;
      if (y > fMaxY) fMaxY = y;
      if (x < fMinX) fMinX = x;
      if (x > fMaxX) fMaxX = x;
    }
  }
}
const inkHeight = fMaxY - fMinY + 1;
const ratio = inkHeight / FAVICON_SIZE;
const faviconOpaque = await opaque(FAVICON_FILE);
const box = (b) => `left=${b.left} top=${b.top} ${b.width}x${b.height}`;
console.log('Favicon check:');
console.log(`  source canvas ${favicon.srcWidth}x${favicon.srcHeight}; logo alpha bbox BEFORE crop: ${box(favicon.before)}`);
console.log(`  logo alpha bbox AFTER crop (cropped image): ${box(favicon.after)}`);
console.log(`  placed in 32x32: ${box(favicon.placed)}`);
console.log(
  `  measured ink bbox in output: x ${fMinX}-${fMaxX}, y ${fMinY}-${fMaxY} (${fMaxX - fMinX + 1}x${inkHeight}); ` +
    `logo height / canvas height = ${inkHeight}/${FAVICON_SIZE} = ${ratio.toFixed(3)} (required 0.85-0.92)`,
);
console.log(`  channels=${fav.info.channels} alpha present=${!faviconOpaque}`);

const faviconOk = ratio >= 0.85 && ratio <= 0.92 && faviconOpaque && fav.info.channels === 3;

if (insideBad > 0 || outsideBad > 0 || !maskableOpaque || !appleOpaque || !faviconOk) {
  console.error('FAIL: icon checks did not pass.');
  process.exit(1);
}
console.log('OK: icon checks passed.');
