# app-store-pack

**English** · [繁體中文](README.zh-Hant.md)

[![CI](https://github.com/Lother13501350/app-store-pack/actions/workflows/ci.yml/badge.svg)](https://github.com/Lother13501350/app-store-pack/actions/workflows/ci.yml)
[![End to end](https://github.com/Lother13501350/app-store-pack/actions/workflows/e2e.yml/badge.svg)](https://github.com/Lother13501350/app-store-pack/actions/workflows/e2e.yml)
[![MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

Type `/debut` in your app's repository. Your iPhone plays your app by itself while it records, and you get a designed set
of App Store screenshots and an App Preview, in every language your app has, in one folder ready to upload.

![A terminal where /debut is typed. An expense app then operates itself, and its App Store screenshots and film appear below the output.](docs/debut.webp)

<sub>A run of the example app with the waits cut out. The output is shortened; the recording is from a simulator.</sub>

It is an [Agent Skill](https://agentskills.io) for Claude Code: instructions for the agent, and a small Swift tool,
`asp`, that does what an agent can't do alone. The agent has the ideas and designs the pages. The tool operates the
phone, records it, draws the files and checks them.

> **0.1.0 is the first release.** Until 1.0, commands and files can change between versions. The
> [changelog](CHANGELOG.md) says how.

## Quick start

You need a Mac with macOS 14 or later, Xcode 26 or later, [Claude Code](https://code.claude.com), and one of these to
record on:

- **An iPhone** on iOS 17 or later with your app on it, and Xcode signed in to your developer team. This is the default.
- **A simulator**, if you have no iPhone at hand. It needs no signing. What uses the hardware, such as the camera, can't
  be recorded there.

There is nothing else to install: no Node, no Python, no ffmpeg.

**1. Install the skill**, once:

```sh
git clone https://github.com/Lother13501350/app-store-pack ~/.app-store-pack
mkdir -p ~/.claude/skills
ln -sfn ~/.app-store-pack/skills/debut ~/.claude/skills/debut
```

**2. Get the iPhone ready.** Connect it by USB, unlock it, and turn on Do Not Disturb. With a simulator, skip this step.

**3. Run it.** Open Claude Code in your app's repository and type:

```
/debut
```

It reads which languages your app has and confirms them with you. You can also name them, or ask for one part:

```
/debut en-US zh-Hant
/debut only the screenshots, in Japanese
/debut on a simulator
```

The first run builds the tool, which takes about a minute.

## The whole flow

It stops twice for your approval, at the steps in bold. The rest runs by itself, unless it needs something from you.
After you answer, Claude Code may ask before it runs `asp` again. Let it, and choose not to be asked again.

| | What happens | What you do | What it leaves |
|---|---|---|---|
| **1. Check** | Looks at Xcode, signing, the iPhone or simulator, and the disk. | Fix what it marks `FIX`, such as turning on Developer Mode. | |
| **2. Content** | If your app needs an account or starts empty, proposes a [demo mode](#getting-your-app-ready). | Approve what it will contain. | A launch argument in your app |
| **3. Flow** | Reads your app's screens and writes down what a user does, step by step. | | `flows/` |
| **4. Record** | Performs the flow on your iPhone or simulator, once per language, while it records its own screen. | On an iPhone, enter your passcode the first time and leave the phone alone. | `takes/` |
| **5. Idea** | Finds the one thing only your app has, and writes about five claims around it. | **Approve the idea and the lines.** | |
| **6. Screenshots** | Designs a page for your app and draws it in every language, for 6.9″ and 6.3″ iPhones. Looks at each picture and fixes what is cut off, overlaps or is too small. | | `screenshots/` `out/` |
| **7. Shot list** | Picks one thing a user gets done, as a list of shots and captions. | **Approve the list.** | |
| **8. Film** | Cuts 15 to 30 seconds from the recordings, with captions, sound and a poster frame. | Watch it. | `previews/` `out/` |
| **9. Review** | Checks every file against Apple's published requirements, then goes through what App Review looks at. | Decide on what it found. | |
| **10. Pack** | Puts it all in one folder. | Look through `index.html`, then upload. | `pack/` |

It never submits anything to Apple.

For a sense of time: with the example app in two languages, whose recordings and pages were already there, the rest took
the agent about seven minutes. Designing a set from nothing takes longer.

## What you get

![Five App Store screenshots of the example app, each composed around its receipt design](docs/crumb.png)

```
AppStorePack/pack/
  index.html                 everything on one page, to look through
  UPLOAD.md                  how to upload it, and which poster frame to choose
  screenshots/<language>/    both iPhone sizes, named in order
  app_previews/<language>/   the film
  metadata/<language>/       your store text, if you have it
```

There is no template. A phone on a gradient with a caption above it is what every other listing looks like, so the skill
has the agent start from your app's own colours and shapes. The example app prints expenses on a receipt, so its set is
one long receipt.

The sources stay in `AppStorePack/`, as a web page and text files per language. Change a line or a colour, or ask the
agent to, and every language is drawn again.

## Getting your app ready

Apps that open to something worth showing need nothing. Others need a **demo mode**: a launch argument that fills the
app with made-up data.

| Your app | What the demo mode replaces |
|---|---|
| Starts empty | The stored entries, with a month of believable ones |
| Needs an account | The signed-in user, with someone who doesn't exist |
| Loads from a server | The responses, with ones kept in the app |
| Waits for an AI model | The answer, with one written beforehand |

Only the inputs are made up. Everything on screen is still drawn by your app.

```swift
#if DEBUG
    if ProcessInfo.processInfo.arguments.contains("-demo") {
        store = .demo()  // made-up data, and nothing is saved
    }
#endif
```

The agent proposes this and shows you the content before it touches your code.
[The example's](examples/Crumb/Crumb/Demo.swift) is about twenty lines.

It also helps to give buttons an `accessibilityIdentifier`. A flow then finds them in every language.

## Without an agent

Everything the agent runs, you can run. From your app's repository:

```sh
alias asp=~/.app-store-pack/skills/debut/scripts/asp
```

| Command | What it does |
|---|---|
| `asp doctor` | Checks that this Mac and the connected device are ready |
| `asp inspect <bundle id>` | Opens an app and lists what is on screen |
| `asp shoot <flow.json> --locale en-US` | Operates the app through a flow while recording |
| `asp render` | Draws the page as screenshots, in every language; `--size iphone-6.9,ipad-13` picks the sizes |
| `asp preview` | Cuts the App Preview, in every language |
| `asp check <folder or files>` | Checks files against Apple's requirements |
| `asp pack` | Gathers it all in one folder |
| `asp specs --live` | Compares the sizes it knows with Apple's pages |

`doctor`, `inspect` and `shoot` use the connected iPhone. Add `--simulator "iPhone 17"` to use a simulator.

`asp check` is useful by itself, when App Store Connect refuses a file and doesn't say why. How to write
[flows](skills/debut/references/flows.md), [screenshots](skills/debut/references/screenshots.md) and
[previews](skills/debut/references/previews.md) is described where the agent reads it too.

## Next to fastlane

They work together. fastlane's `snapshot` takes plain screenshots through UI tests you write, and `frameit` puts a device
and a title around them. This writes the steps for you, designs the pictures and cuts the film. The pack is laid out the
way fastlane's `deliver` reads it, and `UPLOAD.md` has the lines to paste.

## When something stops

| What you see | What to do |
|---|---|
| `Timed out while enabling automation mode` | The iPhone is waiting for its passcode. Unlock it, run again and enter it when asked. |
| `a notification covered the screen` | Turn on Do Not Disturb and run again. |
| `a picture in picture video is over the app` | Close the video, also one pushed off the side of the screen. |
| `stopped answering after step …` | The connection dropped. Use a USB cable. |
| `No iPhone or iPad is connected` | Connect one, or type `/debut on a simulator`. |
| `no development team` | Sign in under Xcode → Settings → Accounts. |
| `/debut` isn't in the list | Check that `~/.claude/skills/debut/SKILL.md` exists, then start Claude Code again. |

## What hasn't been tried

- **`/debut` from nothing, in one go.** Every step has been run on the example app, the recording on a real iPhone too, but
  not yet all of them in one run that starts without recordings and pages.
- **iPad.** Its screenshots are made when you ask for them. Nobody has recorded on a real one yet.
- **An upload through fastlane.** The folder follows fastlane's documentation. No listing has been uploaded from it yet.
- **Other agents.** The skill follows the open format, but has only been run in Claude Code.
- **Other people's apps, start to finish.** If yours gets stuck, [open an issue](https://github.com/Lother13501350/app-store-pack/issues).

## Update, remove, or install as a plugin

```sh
git -C ~/.app-store-pack pull                                       # update
rm ~/.claude/skills/debut && rm -rf ~/.app-store-pack               # remove
rm -rf ~/Library/Caches/app-store-pack                              # and what it built
```

As a Claude Code plugin, the command carries the plugin's name: `/app-store-pack:debut`.

```
/plugin marketplace add Lother13501350/app-store-pack
/plugin install app-store-pack@app-store-pack
```

## The example

[`examples/Crumb`](examples/Crumb) is a small expense app with everything the skill leaves behind: its demo mode, two
flows, the pages its screenshots and captions are drawn from, and the film's edit. Its recordings are made on a
simulator by [the end to end check](.github/workflows/e2e.yml), on every change to the skill.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems as described in [SECURITY.md](SECURITY.md).

## License

[MIT](LICENSE)
