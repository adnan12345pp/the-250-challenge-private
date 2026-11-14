# Design tokens: The 250 Challenge

**Every value below is approximate, verify before use.** No frontend code exists yet.

## How the colors were measured
- Source: the **11 PNGs** found in `docs/design/` (counted from the directory listing when this file was written): `admin-dashboard.png`, `admin-payments.png`, `deactivated-user-dashboard.png`, `edit-profile.png`, `guest-dashboard.png`, `login.png`, `select-donor-profile.png`, `settings.png`, `signup.png`, `splash.png`, `user-dashboard.png`. Filenames are used exactly as they are on disk (the working tree shows `profile-switcher.png` deleted and `select-donor-profile.png` added, so the latter is the current name).
- Method: sharp decodes each PNG to raw RGBA; only pixels with alpha = 255 are counted (10,283,928 px in total). Each channel is **quantized to 8 levels** (`value >> 5`) before counting. **Bucket hex** = the bucket's center color. **Mean** = the average actual color of the pixels that fell in that bucket (extra column, since 8 levels is coarse). Role classes (orange, red, greens, navy text, gray text, peach) are selected by hue/saturation/brightness before bucketing.
- Counts are pixel counts from that run. They measure how much of the mockups a color covers, not how important it is.

## Colors (sampled)

| Token | Bucket hex | Mean hex | Pixels | Where it appears |
|---|---|---|---|---|
| Primary green | `#107050` | **`#047857`** | 114,179 (emerald class) | login CTA, active admin nav, "Contribute" button, progress fills |
| Primary green, dark | `#105050` | **`#005D42`** | 402,442 | signup header, filled CTAs (Create Account, Save Changes), guest "Become a Monthly Waqf Donor" card |
| Accent orange | `#F09030` | **`#FB932D`** | 9,157 (orange class) | "Paid This Month" bar, "Remind All Unpaid" |
| Orange tint (soft) | `#F0D0D0` | **`#FEDCC4`** | 159,907 | pending/deactivated panels, "per share" chips |
| Heading navy (one value) | `#101030` | **`#10182D`** | 26,149 (navy class) | titles, names, headings |
| Body text gray | `#505050` | **`#4F5252`** | 6,720 (gray-text class) | body copy |
| Muted text gray | `#707070` | **`#676C6B`** | 8,643 (gray-text class) | captions, helper text |
| Error red (one value) | `#B01010` | **`#A9020E`** | 2,527 (red class; 5,370 px in the whole class) | "250" mark, Rejected button, Deactivate Profile |
| Divider / border gray | `#D0D0D0` | **`#CED1D4`** | 55,419 | dividers, input borders |

### Background, surface, tinted surface (quantization cannot separate these)
At 8 levels per channel, all light surfaces fall into **one** bucket: `#F0F0F0`, mean `#FAFAFE`, **8,939,774 px**. So the three tokens below come from a separate **exact-color supplement (not quantized)** over pixels with every channel >= 235. This is a deviation from the 8-level rule, listed here so it is not mistaken for quantized data:

| Token | Exact hex | Pixels (exact) |
|---|---|---|
| Surface (cards) | `#FFFFFF` | 3,917,878 |
| Background (app) | `#FAF8FF` | 1,769,953 |
| Tinted surface (inputs, inset panels, table header) | `#F2F3FF` | 914,344 |

### Status colors
Estimated, not sampled (roles read from `admin-payments.png` and `admin-dashboard.png`, colors reused from the tokens above): verified/paid = primary green, pending/not paid = accent orange (tint for chips), rejected = error red, deactivated = muted text gray.

## Brand / logo (separate from the UI palette)
Source: `assets/brand/logo.webp`, 706x812. Only pixels with **alpha = 255** are used (143,415 px used, 429,857 px ignored as partly or fully transparent). Same 8-level quantization, approximate.

| Logo color | Bucket hex | Mean hex | Pixels |
|---|---|---|---|
| Navy (main) | `#101050` | `#021A44` | 104,325 |
| Navy (darker shade) | `#101030` | `#041438` | 16,751 |
| Gold (main) | `#D09010` | `#C48405` | 3,650 |
| Gold (other shades) | `#B09010`, `#B07010` | `#BC8206`, `#B97C06` | 2,812; 2,253 |

- The logo navy (`#021A44`) is not the UI heading navy (`#10182D`).
- The mockups draw the logo differently (a green star badge in headers, a black/orange mark on the splash). Do not take brand colors from the mockups.
- `scripts/generate-icons.mjs` uses `#005D42` (dark green above) as the maskable and apple-touch background.

## Typography (estimated, not sampled)
- Font: **Outfit**, read by eye from the shapes in all mockups except `deactivated-user-dashboard.png`, which renders in a serif fallback (a mockup artifact).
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
| `--control-height` | 48px | minimum height of buttons, inputs and amount chips (touch target) |
| `--logo-splash` | 112px | logo height on the splash screen |
| `--logo-header` | 32px | logo height in the guest header |
| `--qr-size` | 176px | UPI QR image |
| `--focus-ring-width` / `--focus-ring-offset` | 2px / 2px | keyboard focus outline (primary green) |
| `--splash-bar-height` | 4px | thin progress bar on the splash |

Everything else on those screens uses the tokens above (spacing scale, radii, font sizes, colors). The page column is at most 480px wide, centered.

## What the screenshots show
Visual tokens only. Some screens show features that are **not** in the confirmed product rules, so they are not requirements: the share waitlist (`deactivated-user-dashboard.png`), "Register Offline Donor" and "Bank Statement Sync" (`admin-dashboard.png`, `admin-payments.png`), per-row Accept/Reject toggles with bulk accept, and custom guest amounts (`guest-dashboard.png`).
