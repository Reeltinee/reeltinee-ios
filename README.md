# Reeltinee for iPhone and Apple TV

The native app for [Reeltinee](https://github.com/reeltinee/reeltinee), the
self-hosted TV server: live TV with a cable-style guide, films and series, and
recordings, from a Reeltinee server you or someone you know runs. One SwiftUI
codebase, two targets: **Reeltinee** (iPhone and iPad) and **Reeltinee TV**
(Apple TV). Live channels play
through [AetherEngine](https://github.com/superuser404notfound/AetherEngine)
on the device's own decoders, broadcast MPEG-2 included, from the raw stream
Reeltinee's server already serves its in-browser player.

## Installing

[Join the public beta on TestFlight](https://testflight.apple.com/join/jB6ynhxJ). One invitation
covers iPhone, iPad and Apple TV; install Apple's TestFlight app first. The app
needs a [Reeltinee server](https://github.com/reeltinee/reeltinee): you or
someone you know runs it, and you type its address the first time the app opens.

## What it does

- **Sign in** with a pairing code, as Reeltinee's TV sign-in works: the app shows
  a code, someone signed in to Reeltinee approves it at `<server>/pair`. On iPhone
  the "Approve in Safari" button opens that page. The refresh token is kept in
  the Keychain; access tokens are refreshed before they lapse.
- **Live TV guide**, cable style, as Reeltinee's web guide: a hero
  for the program the cursor is on (its art, LIVE, times and minutes left,
  Watch live and Record), then chips (All, Favorites, the categories; the
  start one from the user's guide preference) over the grid: channels down
  and programs across as rounded cells with their art, favorites first (★)
  and hidden channels left out, and an accent line at now. On Apple TV the
  remote moves through the grid: select plays what's on, play/pause comes
  back to now, up from the first row or Menu goes to the chips, and a long
  press adds or removes a favorite (and offers Record…). On iPad a tap
  plays what's on and a sideways drag moves through time. On iPhone (compact
  width) Live TV is a now/next list instead, as the web's on a phone: one
  row a channel (its logo, number and name, what's on with an airtime bar
  and when it ends, and what's next) under the same chips, refreshed as
  programs end. A tap watches live; the chevron or a long press opens the
  channel's day in the grid; a swipe right stars or unstars the channel.
- **Record**, when `GET /api/v1/dvr` says the user may and the
  channel is recordable: a program to come opens Record, Record Series and
  Record New Episodes (a tap, or select); one on now the same from touch and
  hold, or holding select. A red dot marks a recording, a ring an airing a
  series rule will record. Recordings are a row in the Library and play like
  films, with Delete when the server allows it.
- **Catch-up**: a past program the channel's archive keeps is marked ↺ in
  the guide and plays from its start (`POST /api/v1/playback` with
  `catchup: {start, stop}`), seekable through the server (`POST /playback/{id}/seek`): a scrubber on iPhone, left and right
  skip 10 s and up and down 5 minutes on Apple TV.
- **Channel up and down** in the player, in the guide's order: swipe up or
  down on the Siri Remote or the iPhone screen (live channels only).
  On Apple TV, select in the live player opens Sound and Captions (the
  stream's sound and caption tracks), and captions show over the picture;
  "Reconnecting…" sits top right, clear of the channel banner, and
  VoiceOver announces it.
- **Play** a channel: `POST /api/v1/playback {item, profile: "safari", raw: true}`,
  then the engine loads the ticket's `raw_url`. Progress every 30 s keeps the
  ticket alive; closing the player releases it. When the engine asks for a
  retune it gets a fresh ticket (at most three per tune, 20 s apart). A busy
  answer (429) is retried after its Retry-After.
- **Home** (the first of the tabs Home · Live TV · Library · Settings), the
  same layout as the web app's Home: a hero carousel that
  alternates a live channel on now with library picks, then On now (the
  server's `on_now` row), Continue watching, Up next (the next episode of
  each series being watched), suggestions (Because you watched, the sources'
  shelves, whose posters say YOURS or STREAM), Coming soon (release dates on
  the posters), Today's pick in its own panel, and Recently
  added. On now, Continue watching and Up next cards have a long-press menu
  (Record and the favorite, as the Guide's; Mark as Played). The hero grows
  with large text sizes; an unreachable server is named with what to check,
  and a failed refresh says what's shown is from before. Increase Contrast
  and Reduce Transparency firm up the colors and the glass. On Apple TV, Play/Pause on the hero of Home or the Library plays
  what it features, as its first button does: the channel on now, the
  title (Play or Resume), or a series' episode up next; title pages do the
  same. A "Lamp
  on" launch intro covers loading on a cold launch; a tap, or Select, Menu or
  Play/Pause on Apple TV, skips it, and Reduce Motion makes it a fade.
- **Library**: what you have, with no recommendations: All,
  Movies or Shows, with Unwatched, Favorites and a decade; then recordings
  (under All), every film or show, genre tiles, collections (Jellyfin and
  Emby BoxSets, "12 films · 9 owned"), Coming soon, decades and favorites
  (`GET /api/v1/library/landing`). Grids, search, and title pages with
  Resume, seasons and episodes, and More like this (the server's similar
  titles). A title not out yet says "Coming <date>" where Play would be. Films and
  episodes play with resume, seeking and tracks labeled by language; Skip
  Intro, Recap or Preview from the ticket's media segments, and Next Episode
  at the credits. An item with several versions lists them in the player's
  track menu, streamed copies last under "Streamed copies". A file the device refuses is asked for again converted, at
  most 2 tickets of a kind and 4 in all per item within 3 minutes, with a
  0, 2 and 4 s wait; when the owned copy still fails, the first
  streamed copy plays from where it was (`version_auto`,
  `streamed_fallback`, its own 3 tickets), labeled "Streamed". A
  streamed copy the server chose over converting the owned one
  (`streamed_preferred`) is no fallback; when it fails here, the owned
  copy plays instead (`owned`), and only after that another streamed copy.
- **Low data** in the player's settings menu: Off, Auto or On,
  kept on the device. Auto is on while the network is expensive (mobile
  data, a hotspot) or constrained (Low Data Mode). The next video is asked
  for at 720p and 4 Mbps at most (`low_data`), and says "Low data".
- **Picture in Picture** on iPhone, live and on demand; swiping home while
  something plays opens it.
- **Play on**, iPhone only: the players' one button lists
  this iPhone, the Google Cast devices on the Wi-Fi and AirPlay (Apple's own
  picker). A Cast device gets a ticket in Chrome's profile on the Default
  Media Receiver, as the web casts; the player shows "Playing on <device>",
  its controls drive the receiver, and Stop on TV plays on here from the
  receiver's time. AirPlay gets the picture too: when
  AetherEngine says it would stay on the phone (its software path, such as a
  broadcast MPEG-2 channel's raw stream), a channel switches to the server's
  HLS and a film to a converted copy (`Shared/AirPlayPicture.swift`).
- **Ratings and trailers** on film and series pages, as the web's: review
  scores as text ("IMDb 7.8", "RT 92%"), and Trailer, which plays the
  library's own trailer file in the player (`trailer: true`, no watch
  state), else the YouTube trailer: on iPhone in YouTube's
  privacy-enhanced embed in a sheet, on Apple TV in the YouTube app (no
  button without it).
- **Server**: none built in. The first run asks for the address of your
  own Reeltinee server (`reeltinee.example.com`; `https://` is added when left
  out), then signs in there with a code. Settings → Change Server… switches
  (and signs out). A sign-in left by an older build, which had built-in
  servers, is forgotten on update: pair once more. Wording stays neutral
  (no source or service names), as an App Store listing needs.
- **Server contract**: the app uses only Reeltinee's versioned HTTP API (`/api/v1`),
  written down in the server repository as
  [`server/docs/client-api.md`](https://github.com/reeltinee/reeltinee/blob/main/server/docs/client-api.md). It
  speaks API version `1` and works with every public Reeltinee release (1.0.0 and newer;
  internally the minimum is 0.21.0)
  (`ServerCompat.minimumVersion` in `Shared/ServerCompat.swift`). It asks
  `GET /api/v1/server` before choosing a server and at launch. A server that is
  too old, speaks another API version, or doesn't answer like Reeltinee gets a
  screen saying so, with Try Again and Use Another Server. Being offline changes
  nothing. Raise the minimum, and the contract's table, when the app starts
  using something newer.

## The app has no content

Reeltinee plays only what the server you sign in to offers. The app has no
built-in servers, channels, addons or media, and names no source or service.
What a server may carry is up to whoever runs it; see the server's
["Your sources and the law"](https://github.com/reeltinee/reeltinee#your-sources-and-the-law).

## Build

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen); the
Xcode project is generated, not checked in. The app runs on iOS 18 and
tvOS 18 or later.

```sh
xcodegen generate
xcodebuild -scheme Reeltinee -destination 'platform=iOS Simulator,name=iPhone 18 Pro' build
xcodebuild -scheme 'Reeltinee TV' -destination 'platform=tvOS Simulator,name=Apple TV 4K (4th generation)' build
```

To run it on a device, open `Reeltinee.xcodeproj`, pick your own team under
Signing & Capabilities for each target (a free Apple account works: builds last
7 days, and a free account may have three of its own apps installed), change the
bundle identifiers in `project.yml` to your own, then run on the paired device.
No team, provisioning profile or signing key is in the repository.

## Tests

```sh
scripts/test.sh          # both apps; or `ios` or `tv`
```

runs, on the simulators, each app's unit tests (`Tests/ReeltineeTests`: the
client's tokens, requests and errors, the retry and fallback rules in
`RetryLedger`, the guide's time math and cursor, formatting and the
models) and its XCUITest flows (`Tests/ReeltineeUITests` on iPhone,
`Tests/ReeltineeTVUITests` with the Siri Remote on Apple TV: pairing, Home,
the guide, the library, a title page, play refused, Play/Pause on the heroes,
Settings). Debug builds launched with `-ReeltineeUITest`, and the unit tests'
host app, talk to a canned Reeltinee inside the app (`Shared/UITestServer.swift`)
and keep the sign-in in memory: no server, account, network or signing. Release
builds hold none of it. GitHub Actions builds both apps and runs the unit tests
on every pull request (`.github/workflows/ci.yml`). The simulators can't show
everything (Picture in Picture, the Siri Remote's touch surface), so a change to
those says what was checked on a device.

## App Store

The App Store builds come from the same code, released by the maintainer:

- `scripts/archive.sh` makes release archives of both apps and
  `scripts/check-archive.py` checks them; `scripts/upload.sh` sends them to
  TestFlight. Both need the maintainer's team and an App Store Connect API key
  from the environment (`REELTINEE_TEAM_ID`, `ASC_KEY_ID`, `ASC_ISSUER_ID`,
  `ASC_KEY_PATH`), never from the repository.
- `scripts/store-screenshots.sh` takes the store screenshots, from a demo
  server's openly licensed titles when given one, else from an invented
  catalog with drawn art (`Shared/StoreFixture.swift`).
- `fastlane/metadata` holds the listing's text; `scripts/check-metadata.py`
  checks its limits and that it names no source or service.

## How it's made

Reeltinee for iPhone and Apple TV is written by AI coding agents (Anthropic's Claude) under its
maintainer's direction. The maintainer decides what it does and how it looks
and behaves, and uses it at home every day; the agents write the code and
review each other's changes, and nothing merges until the tests pass in CI
(unit tests and UI tests on the iPhone and Apple TV simulators). Bug reports and pull requests are read and answered the same way.

## Privacy

The app sends nothing to its developer: no analytics, advertising, tracking or
crash reporting. It talks to the server you choose, and on iPhone and iPad to
Google's Cast software when you cast. The full policy is
[`Support/Shared/Legal/PrivacyPolicy.txt`](Support/Shared/Legal/PrivacyPolicy.txt),
also under Settings → Privacy Policy.

## Contributing and security

Bug reports and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).
Server problems go to the [server's repository](https://github.com/reeltinee/reeltinee/issues).
Report a vulnerability privately: [SECURITY.md](SECURITY.md).

## License

Reeltinee for iPhone and Apple TV is licensed under the Apache License 2.0
([LICENSE](LICENSE)). It links:

- [AetherEngine](https://github.com/superuser404notfound/AetherEngine), LGPL-3.0
  with an App Store exception, as a Swift package at an exact version
  (`project.yml`), with its optional patent-encumbered components left off. It
  brings FFmpeg and libzvbi (LGPL-2.1-or-later, as dynamic frameworks), dav1d
  (BSD-2-Clause), zimg (WTFPL), libdovi (MIT) and Anime4K's shaders (MIT).
- Google's Cast sender SDK (`GoogleCastDynamic`, iPhone and iPad only): its Swift
  package manifest is Apache-2.0, the SDK binary is Google's under the
  [Google Cast SDK terms](https://developers.google.com/cast/docs/terms), and it
  brings GTMSessionFetcher (Apache-2.0). Swift Package Manager fetches it from
  Google; this repository doesn't redistribute it.
- Barlow Condensed and DM Sans, SIL Open Font License 1.1.

Settings → Acknowledgments shows every license the app carries
(`Support/Shared/Legal`, `Support/Shared/Fonts`). Because the app's source is
public and the LGPL libraries are separate dynamic frameworks resolved by Swift
Package Manager, you can rebuild the app against modified versions of them.
The brand files (`Branding/`, the icons and artwork in the asset catalogs) are
the project's own, made with the help of an AI image generator as
`Branding/README.md` records, and are licensed with the rest of the repository.
The name "Reeltinee" and its logo identify this project: forks should use their own.
