---
name: debut
description: Operates an iOS app on the user's own iPhone or iPad while recording the screen, designs App Store screenshots around the app's real interface in every language and size, cuts App Previews from the recordings with designed captions, checks it all against Apple's current requirements, and packs it in one folder ready to upload. Use when the user wants footage, screenshots, a designed screenshot set, an App Preview video or everything for an App Store listing of their app, or asks whether their listing files meet Apple's specs or why App Store Connect refused one.
argument-hint: "[languages, such as en-US zh-Hant]"
allowed-tools: Bash("${CLAUDE_SKILL_DIR}/scripts/asp" *) Read(~/.claude/skills/debut/**) Read(~/.app-store-pack/**)
license: MIT
compatibility: macOS 14 or later with Xcode 26 or later
---

# Debut

`scripts/asp` in this skill's folder is the tool. In Claude Code, call it as `"${CLAUDE_SKILL_DIR}/scripts/asp"`. It
builds itself the first time it runs. Run it from the app's repository.

Started as `/debut`, with or without languages after it, make the whole pack. The languages are App Store Connect
locales. Without any, read which ones the app is localized in from its project, and confirm the list with the user
before anything is recorded. Words after the command that aren't languages say what to make instead, such as only the
screenshots, or where to record, such as on a simulator.

For the whole pack, go through the sections in order. Stop twice for the user: at the idea and lines of the
screenshots, and at the shot list of the film. Everything lives in `AppStorePack/`: `flows/`, `screenshots/` and
`previews/` are sources to keep in git; `takes/`, `out/` and `pack/` are made from them, so name those three in
`AppStorePack/.gitignore`.

## Record the app

1. Run `scripts/asp doctor` and fix what it marks FIX with the user. The device records its own screen, so both USB
   and the network work; USB is the one that doesn't drop. If no device is connected, ask the user whether to connect one
   or record on a simulator.
2. Make sure the app is installed on the device and has believable content. If it needs an account or starts empty,
   propose a demo mode: a launch argument, in debug builds only, that fills the app with made-up data and saves
   nothing. Show the user what it will contain before adding it.
3. Find the elements with `scripts/asp inspect <bundle id>`, then write a flow. Read
   [references/flows.md](references/flows.md) first.
4. Run `scripts/asp shoot <flow.json> --locale en-US`, once per language. Tell the user beforehand to turn on
   Do Not Disturb, close any picture in picture video, also one pushed off the side of the screen, keep the device
   unlocked and not touch it: a notification or a floating video stops the take. The first time, the device asks for
   its passcode to allow UI automation, and only the user can enter it.
5. Look at the screenshots yourself before going on. Reshoot if a screen is empty, cut off, or in the wrong language.

A take is left in `AppStorePack/takes/<flow>/<locale>/`: `recording.mov` (native size, 30 frames a second, starting
when the app has opened), `shots/`, and `take.json` with the time of every mark.

On a simulator, which is for when the user asks for one or has no device:

- Run `scripts/asp doctor --simulator "iPhone 17"`. It needs no certificate, no passcode and no Do Not Disturb. It
  prints the simulator's UDID: give `inspect` and `shoot` that one, `--simulator <UDID>`, since several can share a name.
- Build the app for it and install it first: `xcrun simctl bootstatus <UDID> -b`, `xcodebuild build` with
  `-destination "id=<UDID>"`, then `xcrun simctl install <UDID> <the .app>`.
- What needs the hardware, such as the camera, can't be recorded there. Say so before writing a flow around it.

## Design the screenshots

Read [references/screenshots.md](references/screenshots.md) first. In short: find what only this app has, tell it in
about five claims, show the user the idea, then design a page for it and run `scripts/asp render`. Look at every
picture yourself before showing the set.

## Cut the App Preview

Read [references/previews.md](references/previews.md) first. In short: pick one thing a user gets done, show the user
the list of shots and lines, then write the edit and its captions and run `scripts/asp preview`. Look at the overview
in every language, then give the user the film to watch.

## Check files

```sh
scripts/asp check <folder or files>   # every problem App Store Connect would refuse, and why
scripts/asp specs                     # the sizes Apple accepts
scripts/asp specs --live              # compare them with Apple's pages right now
```

Explain each error in the user's language and say how to fix it. Do not guess sizes or limits from memory;
`asp specs` prints what Apple publishes, with the date it was checked.

## Review it as Apple would

`asp check` cannot see what a picture says. Before handing anything over, go through
[references/review.md](references/review.md) with the pictures open, and tell the user what you found.

## Pack it

```sh
scripts/asp pack                             # AppStorePack/pack/
scripts/asp pack --text fastlane/metadata    # with the store text, one folder per language
```

The folder is laid out the way fastlane uploads it. It holds `index.html`, everything on one page, and `UPLOAD.md`, how
to upload it by hand or with fastlane and which second to choose as each film's poster frame. Lines that start with
`note` name what is missing in a language or older than its source; deal with them or tell the user. Give the user
`index.html`, the steps in their language, and what the review found.

## Never

- Never submit anything to Apple. The user uploads the files.
- Never put real people's data in a recording or a screenshot.
