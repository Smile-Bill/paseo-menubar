# Changelog

Notable changes to Paseo Icon. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and this project
follows [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

Entries describe what changed for someone running the app. Refactors, tests, and
documentation are left to the git history.

## [0.5.14] — 2026-12-11

### Changed

- Done workspaces are sorted by when the daemon reports that they entered
  Done, newest first. Expanding the list requires no session-history requests.
- Done scrolls within its own section, with an overlay indicator that leaves
  row widths stable. The panel can still scroll if other sections fill it.

### Fixed

- The panel stays anchored below the menu bar as its content grows or shrinks.

## [0.5.8] — 2026-12-11

### Fixed

- A row could reopen the panel still highlighted, though the pointer was
  elsewhere — and not always the same row, because it was whichever row the
  pointer last touched before the panel closed, showing wherever the rows now
  sat. A window that is hidden is never told the pointer left, so the panel
  now starts every open with fresh row state — and at the top of its list.

## [0.5.7] — 2026-12-11

### Fixed

- A single click opened the panel and immediately closed it again: the close
  path listened for the mouse button coming up, and the release of the very
  click that opened the panel qualified — long-pressing was the only way to
  keep it open. The panel now closes on the next press outside it (the status
  item's own click is left to its toggle), on Escape, or when another app
  comes forward, and a click toggles it.

## [0.5.6] — 2026-12-11

### Fixed

- The panel tracked its rows unreliably: opening it, or expanding and
  collapsing **Done**, sometimes left the rows floating in a window sized for
  an earlier state, with a scrollbar down its edge. The `MenuBarExtra` window
  the panel lived in grows with its content and never shrinks, and three
  rounds of resizing tricks could not make one window obey two writers.

### Changed

- The tray is now an `NSStatusItem` and an `NSPanel` owned outright by the
  app (`TrayPanelController`). The panel's frame is written from one number —
  the height SwiftUI measures for the rows, clamped to the cap — so it fits
  its content in every state, and the scrollbar is gone. Clicking outside,
  pressing Escape, or switching apps still closes it.

### Added

- The panel footer names the running version (`Paseo Icon x.y.z`), so the
  build on screen can be told from the build on disk.

## [0.5.0] — 2026-12-11

This is the first release under this fork's own line. From here the fork is
maintained independently; upstream's releases are tracked for compatibility
and cherry-picks, not for features.

### Added

- When a running session is on the menu bar, the label shows what that session
  is doing right now: the tool call in flight, or the latest model output as it
  streams, or the plan step under way. Thinking is never shown. Workspace rows
  in the panel show the same as a dim subtitle. The live feed is subscribed only
  for the session being displayed, and unsubscribes when the display is switched
  to counts alone.
- A Simplified Chinese interface, following macOS's language preferences, and a
  Chinese README.
- A daemon password saved in Keychain when a direct connection needs one, with
  **Save and Retry**, **Remove Saved Password**, and precedence over the desktop
  app's own credential.

### Changed

- The panel groups work into three layers instead of mirroring the sidebar's
  five buckets: a unified **Needs you** list, then the running sessions, then
  **Done**, which is a collapsible section and starts collapsed. The Needs you
  list gathers every workspace waiting on input, failed, or ready to review,
  together with finished conversations Paseo still marks unread, ranked most
  urgent first — input, then failure, then finished. The same fact is never
  listed twice: a finished conversation replaces its workspace's
  ready-to-review row, because its click is the one that clears the unread
  flag. The menu bar badge is the list's count, shown as a bell beside the
  running-session count, so the icon, the summary, and the list finally say
  the same number.
- Releases are built by this fork's CI as ad-hoc signed zip archives, unsigned
  and not notarized.

### Fixed

- Collapsing a long **Done** section now shrinks the panel; the resizer had
  measured the scroll view's clamped height as the content height and left the
  rows floating in a panel sized for the expanded menu.

[0.5.0]: https://github.com/Smile-Bill/paseo-menubar/compare/v0.4.0...v0.5.0

## [0.4.0] — 2026-10-05

**This release requires macOS 14 (Sonoma) or later.** Earlier releases ran on
macOS 13.

### Added

- The menu bar item turns red when a workspace needs you: one that is waiting
  for input, has failed, or is ready to review. A workspace in a state this
  version does not recognise, or on a host that is disconnected, never turns it
  red, since there is no telling whether it needs you.

### Changed

- The app is now a native Swift menu-bar app rather than an Electron one. It
  reads the same host registry, shows the same five state buckets with the same
  labels and order, opens the same deep links, and installs through the same
  Homebrew cask, so there is nothing to reconfigure. It launches faster and uses
  a fraction of the memory.
- **The menu is now a panel rather than a native menu.** Section headings are
  now prominent, but the panel does not yet respond to the arrow keys,
  type-to-select, or VoiceOver's menu navigation the way the menu did. ⌘Q still
  quits.
- The list of hosts collapses into a single row summing up how many are
  connected, and expands to show each one. The host a workspace runs on is drawn
  smaller and quieter than the workspace's own name.
- Host names no longer end in `.local`, including the names the Paseo desktop
  app gives hosts by default.
- A workspace in a state this version does not recognise now gets its own row
  saying so. It used to disappear, which made a busy fleet look idle after a
  Paseo update added a state.
- The menu bar glyph is drawn at Retina scale. It was being drawn at half
  resolution on every Retina display.

### Fixed

- A corrupted entry in the desktop app's storage could make the menu bar item
  vanish on every launch, with no error to explain it. Those reads are now
  bounded and report as a named error row.
- Two menu rows that happened to read the same could collapse into one, hiding
  an overflow or truncation notice. Each row now carries its own identity.

## [0.3.0] — 2026-09-03

**This release requires macOS 13 or later.** Earlier releases ran on macOS 12.

### Changed

- Updated to Electron 44, which is what raises the macOS requirement. If you are
  on macOS 12, stay on 0.2.0: Homebrew will not offer you this version, and a
  manually installed copy will not launch.

## [0.2.0] — 2026-09-03

Hosts now come from the Paseo desktop app instead of from a config file of this
app's own. There is nothing to configure and nothing to pair.

### Added

- Install with Homebrew: `brew install --cask gpambrozio/tap/paseo-menubar`.

### Changed

- The host list is read from the Paseo desktop app's own storage, so the tray
  shows exactly the hosts the app knows about, and picks up additions and
  removals without a restart.
- The **Working** bucket uses a sport-shoe icon, matching the Paseo sidebar.
- A host that cannot be read is reported as a `Configuration error` row rather
  than being dropped, and one unreadable host no longer costs you the others.

### Removed

- **The app's own `config.json` host list.** An existing file is left on disk
  untouched, but it no longer has any effect. Hosts paired in the Paseo desktop
  app appear automatically; hosts that only ever existed in this file will not.
- **The clipboard pairing flow** and its menu item. Pair hosts in the Paseo
  desktop app instead.

### Fixed

- A torn read of the desktop app's storage — the app writing while the tray
  reads — no longer yields a stale host list in silence.
- The storage watcher is re-established if it dies, so host changes are still
  picked up after the desktop app is reinstalled or updated.
- Reordering hosts in the desktop app no longer forces every connection to be
  rebuilt.
- Two hosts claiming the same daemon are rejected instead of quietly shadowing
  each other.

## [0.1.0] — 2026-08-17

First release.

### Added

- A menu-bar icon showing the most urgent bucket across every host, badged with
  how many workspaces are in it. Only **Needs input**, **Failed**, and **Ready
  to review** are counted, so the badge clears once the rest is just running.
- A menu grouping workspaces into the same five buckets as the Paseo sidebar,
  with the sidebar's own labels and order.
- Clicking a workspace opens it in the Paseo desktop app, falling back to the
  host's web UI when the app cannot take the link.
- A per-host connection status row, so a daemon that has gone away is visible
  rather than silently missing.
- Signed and notarized builds of both the app and the disk image, so Gatekeeper
  opens them without a right-click detour. Apple Silicon only, macOS 12 or later.

[0.4.0]: https://github.com/gpambrozio/paseo-menubar/compare/v0.3.0...v0.4.0
[0.3.0]: https://github.com/gpambrozio/paseo-menubar/compare/v0.2.0...v0.3.0
[0.2.0]: https://github.com/gpambrozio/paseo-menubar/compare/v0.1.0...v0.2.0
[0.1.0]: https://github.com/gpambrozio/paseo-menubar/releases/tag/v0.1.0
