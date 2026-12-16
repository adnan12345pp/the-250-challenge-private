# Design tokens: The 250 Challenge

The UI follows the supplied Stitch mobile redesign HTML screens. The references guide visual styling only: preserve the existing application copy, routes, product rules, and interactions.

The color values below come from the reference screens' Tailwind theme and are implemented as CSS variables in `src/styles/tokens.css`. The app keeps its existing self-hosted Outfit font rather than adding the mockup's external Google Fonts requests.

## Colors

| Token | Value | Use |
|---|---|---|
| Primary green | `#00462E` | Filled actions, campaign hero, selected controls |
| Primary teal | `#0F766E` | Accent and progress |
| Success | `#146C43` | Verified status |
| Success container | `#D1FADF` | Verified status chip |
| Warning | `#B45309` | Pending status |
| Warning container | `#FEF3C7` | Pending status chip |
| Error | `#BA1A1A` | Errors and destructive actions |
| Error container | `#FFDAD6` | Rejected status chip |
| Heading / body text | `#181D1A` / `#3F4943` | Primary and supporting text |
| Muted text | `#6F7A72` | Captions and helper text |
| Divider / outline | `#BFC9C1` | Card, input, and section borders |
| Background | `#F7FAF5` | App canvas |
| Surface | `#FFFFFF` | Cards |
| Tinted surface | `#F1F5F0` | Inputs and inset panels |

## Brand / logo (separate from the UI palette)
Source: `assets/brand/logo.webp`, 706x812. Only pixels with **alpha = 255** are used (143,415 px used, 429,857 px ignored as partly or fully transparent). Same 8-level quantization, approximate.

| Logo color | Bucket hex | Mean hex | Pixels |
|---|---|---|---|
| Navy (main) | `#101050` | `#021A44` | 104,325 |
| Navy (darker shade) | `#101030` | `#041438` | 16,751 |
| Gold (main) | `#D09010` | `#C48405` | 3,650 |
| Gold (other shades) | `#B09010`, `#B07010` | `#BC8206`, `#B97C06` | 2,812; 2,253 |

- The logo navy (`#021A44`) is not the UI heading color (`#181D1A`).
- The mockups draw the logo differently (a green star badge in headers, a black/orange mark on the splash). Do not take brand colors from the mockups.
- `scripts/generate-icons.mjs` uses `#005D42` (dark green above) as the maskable and apple-touch background.

## Typography
- Font: **Outfit**, self-hosted with `@fontsource/outfit`.
- Weights seen: 400, 500, 600, 700. Rough sizes: captions 11-12 px, body 14 px, section titles 16-18 px, page titles 22-24 px, big figures 32 px and up.

## Spacing scale (estimated, not sampled)
4, 8, 12, 16, 20, 24, 32 px. Card padding about 16-20, page gutter about 16-24, gap between cards about 16-20.

## Radius (estimated, not sampled)
Cards about 16, buttons and inputs about 12-16, chips and progress bars fully round (9999), avatars circular.

## Shadow (estimated, not sampled)
- Card: `0 1px 2px` plus `0 4px 16px`, navy at about 6% opacity.
- Primary CTA: slightly deeper, green-tinted, about `0 4px 12px` at 25%.
- Splash logo tile: a light warm (orange) glow.

## Sizes added for the guest screens (estimated, not sampled)
These are not measured from the screenshots. They were approved for the splash and guest dashboard and live in `src/styles/tokens.css`; verify them against the design.

| Token | Value | Used for |
|---|---|---|
| `--control-height` | 48px | minimum height of buttons and inputs (touch target) |
| quick amount chip | 44px | minimum height of quick amount choices |
| `--logo-splash` | 112px | logo height on the splash screen |
| `--logo-header` | 32px | logo height in the guest header |
| `--qr-size` | 176px | UPI QR image |
| `--focus-ring-width` / `--focus-ring-offset` | 2px / 2px | keyboard focus outline (primary green) |
| `--splash-bar-height` | 4px | thin progress bar on the splash |

Everything else on those screens uses the tokens above (spacing scale, radii, font sizes, colors). The page column is at most 480px wide, centered.

## What the references show
Treat mockups as visual guidance only. Do not copy their changed labels or add features that are outside the confirmed product rules. Older screenshots in `docs/design/` include a share waitlist, "Register Offline Donor", "Bank Statement Sync", per-row Accept/Reject toggles, and custom guest amounts; these are not product requirements.
