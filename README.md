# Paseo Icon

[English](README.md) | [简体中文](README.zh-CN.md)

A menu-bar indicator for [Paseo](https://paseo.sh) workspaces on macOS. It shows
which of your workspaces need input, failed, are ready to review, or are still
working, and lets you jump straight to one from the tray — no window, no dock icon.

Licensed under AGPL-3.0-or-later. See [LICENSE](LICENSE).

## What it looks like

The tray icon is whichever bucket is most urgent across every host you watch,
badged with how many entries need you. The panel groups the work into three
layers — **Needs you**, the running sessions, **Done** — and clicking a row
opens it in Paseo.

<table>
<tr>
<td align="center" width="33%"><b>Needs input</b><br>an agent is waiting on you</td>
<td align="center" width="33%"><b>Ready to review</b><br>an agent finished, unreviewed</td>
<td align="center" width="33%"><b>Working</b><br>nothing needs you, so no count</td>
</tr>
<tr>
<td valign="top"><a href="docs/screenshots/needs-input.png"><img width="100%" src="docs/screenshots/needs-input.png" alt="Tray menu with a workspace in the Needs input section"></a></td>
<td valign="top"><a href="docs/screenshots/ready-to-review.png"><img width="100%" src="docs/screenshots/ready-to-review.png" alt="Tray menu with a workspace in the Ready to review section"></a></td>
<td valign="top"><a href="docs/screenshots/working.png"><img width="100%" src="docs/screenshots/working.png" alt="Tray menu with workspaces only in the Working and Done sections"></a></td>
</tr>
</table>

The **Needs you** list gathers every workspace waiting on input, failed, or
ready to review, together with finished conversations Paseo still marks
unread, ranked most urgent first — input, then failure, then finished. A
finished conversation and its workspace's ready-to-review row are the same
fact seen from two sides, so the list carries it once, under the
conversation's own name: that is the click that opens it and clears the
unread flag. The rows carry the mark of what is being asked — a hand for
input, a cross for a failure, a green check for a finished conversation — so
the grouping costs no information. Click any screenshot for a full-size copy.

The running sessions follow beneath the list, each showing what its agent is
doing right now, and **Done** is a collapsible section that starts collapsed —
click its heading to expand or fold it away.

Below the workspaces, each host reports whether it is connected, so a daemon
that has gone away is visible rather than silently missing.

## Install

Download the dmg from [the latest release](https://github.com/Smile-Bill/paseo-menubar/releases/latest),
open it, and drag `PaseoIcon.app` onto the `Applications` folder beside it. A
plain zip of the app is attached to the release as well, if you prefer to copy
it yourself.

Builds are Apple Silicon only and need macOS 14 or later. This fork's builds
are ad-hoc signed and not notarized, so the first launch may need a
right-click → **Open**, or `xattr -cr PaseoIcon.app` on the installed app.

This repository is an independently maintained fork of
[gpambrozio/paseo-menubar](https://github.com/gpambrozio/paseo-menubar); the
upstream Homebrew cask (`brew install --cask gpambrozio/tap/paseo-menubar`)
installs the upstream build, not this one.

To remove the app, use **Remove Saved Password** in the tray first if you
saved one in Keychain, quit from the tray (**Quit Paseo Icon**), and delete
it from `/Applications`.

## Requirements

Paseo Icon needs the [Paseo desktop app](https://paseo.sh) installed and at
least one host paired in it. It does not run agents itself — it is a status
indicator and launcher for daemons the desktop app already knows about.

## Hosts

There is nothing to configure. Paseo Icon reads the host list straight out of
the Paseo desktop app's own storage, so it shows exactly the hosts the app's
sidebar shows, with the credentials the app already holds. Pair a host in the
Paseo app and it appears in the menu bar within a moment; remove it there and
it goes away.

For a direct connection, expand the host summary and choose **Daemon password…**
under the host. **Save and Retry** saves the password in macOS Keychain and
reconnects that host. The saved password takes precedence for that host and
endpoint. **Remove Saved Password** restores the desktop app credential.

If the tray shows **No hosts yet**, the desktop app has no hosts paired. If it
shows a configuration error naming the Paseo app, the app is not installed or
its storage could not be read; the row opens the app, which is where every
one of those is fixed.

## Menu bar display

The bell and sneaker counts show how many entries the Needs you list holds and
how many sessions are running. The menu bar display picker can show counts
alone, cycle through every running session, or cycle through sessions selected
in the panel. Click a session in the panel to open it in Paseo.

When a running session is on the menu bar, the label shows what that session is
doing right now rather than its name: the tool call in flight (**Running
`npm test`**, **Reading `MenuBarLabel.swift`**, **Editing…**, **Searching…**),
or, when no tool is running, the latest model output as it streams in, or the
plan step currently under way. The agent's thinking is never shown; if a turn
has just started and has produced nothing yet, the label falls back to the
session name until output arrives. Workspace rows in the panel keep the session
name and show the same live content as a dim subtitle beneath it.

The live feed is subscribed only for the session the menu bar is actually
displaying — switching the display to counts alone unsubscribes, so idling
costs nothing.

The interface follows macOS language preferences. English and Simplified Chinese
are bundled. To add a language, copy the English `Localizable.strings` catalog
under `PaseoIconCore/Resources` to the new language's `.lproj` directory, translate
the values, and add its language identifier to `CFBundleLocalizations` in
`scripts/native-bundle.mjs`.

## Development

The app is a Swift package in `PaseoIconPackage/`. What is left at the root is
build tooling under `scripts/`.

```bash
npm install
npm run icons                               # tray glyphs and the app icon
swift run --package-path PaseoIconPackage PaseoIcon
npm run typecheck
npm test                                    # the scripts suite, then swift test
npm run dist -- --version 0.4.0             # build an unsigned bundle
```

The tray glyphs are generated by `npm run icons` and are not committed. The
directory they land in is, empty, because the package declares it as a resource
and will not build without it — a clone that skips the icon step builds and
tests fine, and the app names the missing glyph at launch.

On macOS with Homebrew's `libvips` installed, `npm install` needs
`SHARP_IGNORE_GLOBAL_LIBVIPS=1` set, or `sharp` tries to build against the
Homebrew copy and fails:

```bash
SHARP_IGNORE_GLOBAL_LIBVIPS=1 npm install
```

## Platform support

macOS only. Windows and Linux are not built yet.

## Design

`docs/superpowers/` holds the design documents this app was built from and the
plans that followed them. The design documents bind; the plans are kept as a
record of why things are shaped the way they are, not as instructions.
[AGENTS.md](AGENTS.md) covers the conventions.
