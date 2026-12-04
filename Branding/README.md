# Reeltinee branding

The brand for the public name of the Reeltinee iPhone/Apple TV app and server. Settled on 2026-11-25.

| Path | What |
|---|---|
| `UI-MOTIF.md` | The UI motif spec: tokens, type, spacing, motifs, key screens, icons. Start here. |
| `LAUNCH.md` | The launch animation ("Showtime"): layers, layout, timing, loading rules. |
| `tokens/reeltinee.json` | Color, type, spacing and radius tokens (source of truth). |
| `kit/` | The owner's brand kit (made with ChatGPT, 2026-11-25), unchanged: logos, icons, tvOS layers, motifs. `KIT-README.md` and `KIT-BRIEF.md` are its notes. The early concept boards are not kept here, because they held film stills. |
| `assets/` | Corrected logos, iOS icons (plus small variants), and tvOS layers with exports. |
| `mockups/fixes/` | Before/after boards for the kit fixes and the marquee bulb polish. |
| `mockups/screens/`, `mockups/motifs.*` | Key screen mockups and the motif sheet. |
| `tools/` | Build scripts (Python and fontTools, rsvg-convert). |

Fonts: Barlow Condensed, DM Sans and Lobster Two are all SIL OFL 1.1. For the brand build they are
downloaded by `tools/fetch-fonts.sh` and not committed. The apps bundle Barlow Condensed and DM Sans
(`Support/Shared/Fonts`, built by `tools/app_fonts.py`, each family's OFL.txt beside it; Settings
shows the licenses). Lobster Two is only ever outlined inside the logo artwork.
