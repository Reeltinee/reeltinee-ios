# Reeltinee implementation brief

Use the accompanying assets as design inputs. Do not rename repositories or purchase domains. The brand name is Reeltinee (one initial R, two final e characters). Tagline: Showtime, your time.

## Visual system
- Flat marquee R, coral face and cream bulbs; primary identity is teal, coral, and cream. No metallic bevels, heavy glow, gradients on the primary mark, or faux velvet. The small-size monochrome mark is available.
- Default theme Mid-Century Modern; optional Sunset Matinee. Use the same layout, navigation and functionality in both. Persist theme preference using the project's existing settings mechanism.
- Use dark neutral/deep teal or dusk surfaces to let film art dominate. Reserve decorative starbursts, signage, and drive-in artwork for onboarding, empty states, launch and promotional surfaces.
- Use Barlow Condensed for display headings and DM Sans for UI/body. For compact metadata prioritize legibility; respect system type scaling.
- Use actual logo SVG or PNG assets, not a text recreation. The concept reference contains a duplicated R in the lockup; the corrected assets take precedence.

## Platform integration
- iOS: use opaque 1024 square PNG, no pre-rounded mask. Alternative icon is optional and separate from theme preference.
- tvOS: use the three aligned layers as source artwork; adapt dimensions to the current Xcode asset catalog and validate on device. Focus rings, legibility and parallax are more important than decoration.
- Web: prefer SVG, CSS variables, dark background and visible keyboard focus. Use 32px preview or simplified mark for favicon.
- Check text contrast (WCAG AA where applicable), reduced motion, dynamic type, focus states and small icon readability. Do not assume every palette pair passes contrast.

## Implementation order
1. Inspect existing architecture and reuse its theme system.
2. Import assets and map tokens to existing semantic colors.
3. Implement branding and the two themes without altering unrelated features.
4. Test across supported devices and document differences.

Do not treat concept-board screenshots as actual interface specifications; they convey aesthetic direction only.
