# Reeltinee launch animation, "Showtime"

Status: built for the iPhone and Apple TV app (reeltinee-ios `Shared/LaunchIntro.swift`). The web UI
builds its version from this spec.

A short animation for entering Reeltinee. It covers the background loading and never makes
anyone wait for it.

## Logo: the real lockup, never redrawn

The animation uses the merged logo from `Branding/`. **There is one R:** the marquee R followed by
"eeltinee". The owner's mockup showed the R and then the full word, so it read "RReeltinee". The
mockup sets only the scene and the motion, so take every logo element from the kit:

| Layer | Source | Notes |
|---|---|---|
| Marquee R | `tools/marquee.py` via `Shared/MarqueeGeometry.generated.swift` | Drawn live so each bulb can light. Face coral `#D94A3A` (Sunset `#C54E30`), rim and bulbs cream `#F7E9DB`, rim 7 units (10 in the small density). Sits at (5, 5) in the lockup's 754×245 box. |
| Script "eeltinee" | `assets/launch/script-<theme>.svg` | Cut out of the wordmark on its own 754×245 canvas, so it lines up exactly. |
| Swoosh | `assets/launch/swoosh-<theme>.svg` | Same canvas. |
| Starburst | `kit/artwork/starburst.svg` | Gold `#F6B347`, at the lockup's upper right (97 %, 8 %), a third of its height. |

`tools/build_app_assets.py` writes the cut-out layers and the app's image sets.

## Scene: vector layers, not a video or a GIF

Each layer is separate, so it scales to any screen:

| Layer | Behavior | Mid-Century Modern | Sunset Matinee |
|---|---|---|---|
| Sky | Stretches to fill. Vertical gradient down to the horizon. | `#102B2D` → `#0E5A5A` → `#0E7C7B` | `#201521` → `#3B1E47` → `#5A2A6C` |
| Stars | Nine small dots at fixed fractions of the sky | cream, 55–100 % | same |
| Sunset band | Low behind the trees, 20 % of the height | `#E9774A` fading up, into gold `#F6B347` at the horizon | `#C54E30` → gold |
| Trees | Anchored to the bottom, from the horizon down | `#15484A` | `#36243D` |
| Car roofs | Along the bottom edge, about one per 170 units of width | `#0B2022` | `#170F18` |
| Screen | 16:9, centered, on a post. Starts dim (28 % cream), glows on to 94 % with a soft cream glow. | `#F7E9DB` | `#F6E8D6` |
| Lockup | Centered in the safe area, above the screen | (above) | (above) |

Layout (fractions of the display):
- **Portrait phone:** horizon at 80 % of the height; screen 58 % of the width; lockup up to 80 % of
  the width (440 pt at most), high in the space above the screen.
- **Landscape and TV (16:9):** horizon at 78 %; screen 34 % of the width; lockup 40 % of the width
  (820 pt at most). The scene runs wide.

## Motion (seconds from the first frame)

| Time | What happens |
|---|---|
| 0 | The first frame is exactly the static launch screen: plain `#102B2D`. No flash. |
| 0–0.12 | The scene comes up out of that color. |
| 0.08–0.5 | The bulbs light one after another round the R (20 bulbs at full density or 13 at small density; each flashes warm `#FFD98A` with a glow). |
| 0.35–0.6 | The R takes a warm gold glow. |
| 0.3–0.7 | "eeltinee" writes itself in, revealed left to right. |
| 0.6–0.8 | The swoosh draws, left to right. |
| 0.72–0.95 | The starburst twinkles: it swells in, turns slightly, and settles. |
| 0.75–0.95 | The drive-in screen glows on, as if the projector started. |
| ready | **The screen opens:** the app shows through the screen, which grows to fill the display (0.45 s, ease in-out). This is the hook. |

**Tied to loading, not a fixed length.**
- The app is ready (Home's first load has settled, or there's nothing to load): the screen opens as
  soon as the logo is lit. About 1.4 s in all.
- Loading runs long: a calm loop. The bulbs chase slowly (every third one brighter, 0.45 s a step),
  the stars twinkle, and the starburst twinkles every 2.2 s.
- After 6 s it gives way whatever happens; the screen behind shows its own loading or error state.
- A tap skips it (on Apple TV: Select, Menu or Play/Pause): a 0.25 s fade.
- **Reduce Motion:** the lit logo and scene, still, then a crossfade when ready.
- No sound. Only on a cold launch: not on a return to the app, nor after signing out.
- VoiceOver reads it as one image, "Reeltinee", and its action skips it.

## Themes

The scene follows the theme chosen in Settings: Mid-Century Modern (the default) or Sunset
Matinee. The launch screen itself is static and always Mid-Century `#102B2D` (Apple requires a
static launch screen); the Sunset scene comes up out of it.

## Web

Build the same layers as inline SVG with CSS or Web Animations, from the same files and timings.
Show it over the first load; open the screen when the app's first data has arrived; honor
`prefers-reduced-motion` with the still frame and a crossfade.
