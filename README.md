# app-store-pack

Record, design and package everything your App Store listing needs, from your real app.

![Five App Store screenshots of an example app, each composed around its receipt design](docs/crumb.png)

An [Agent Skill](https://agentskills.io) for Claude Code and other coding agents. Run it in your
app's repository and it will:

1. **record** your app on your own iPhone while it is operated step by step, with or without a cable,
2. **design** a set of App Store screenshots for this app, not from a fixed template,
3. **cut** a 15–30 s App Preview from the recordings,
4. **check** every file against Apple's published requirements, and
5. **package** it all in the layout fastlane and App Store Connect expect.

It never submits anything to Apple. You look through the pack and upload it.

> **Status: in development.** Nothing is released yet. See [the roadmap](#roadmap).

## Install

You need a Mac with macOS 14 or later and Xcode 26 or later. There is nothing else to install: no Node, no Python, no
ffmpeg.

In Claude Code:

```
/plugin marketplace add Lother13501350/app-store-pack
/plugin install app-store-pack@app-store-pack
```

For another agent, copy `skills/app-store-pack` into the folder it reads skills from.

## Use

Connect your iPhone, open your agent in the app's repository and say what you want:

> Make the App Store pack for this app, in English and Traditional Chinese.

The agent shows you its idea for the screenshots and the list of shots for the film before it makes them. Your iPhone
asks for its passcode once, to allow the app to be operated. Turn on Do Not Disturb and close
any picture in picture video: either one over the app stops the recording.

What you get, in `AppStorePack/pack/`:

```
index.html                    everything on one page, to look through
UPLOAD.md                     how to upload it, and which poster frame to choose
screenshots/en-US/            every size, named in order
app_previews/en-US/           the film
metadata/en-US/               your store text, if you have it
```

The sources stay beside it. Change a line of text or a colour, run `asp render`, `asp preview` and `asp pack` again, and
every language and size follows.

## The example

[`examples/Crumb`](examples/Crumb) is a small expense app with a demo mode, the flows that operate it, the pages its
screenshots and captions are drawn from, and its film's edit.

## Roadmap

- [x] Checks against Apple's requirements, with a weekly comparison to Apple's live pages
- [x] Operate and record an app on a real iPhone
- [x] Designed screenshots
- [x] App Preview
- [x] Packaging
- [ ] v0.1.0

## License

[MIT](LICENSE)
