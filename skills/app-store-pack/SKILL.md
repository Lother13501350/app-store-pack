---
name: app-store-pack
description: Checks App Store screenshots, App Previews and store text against Apple's current requirements. Use when the user asks whether their App Store screenshots, preview video or listing text meet Apple's specs, or why App Store Connect refused a file.
license: MIT
compatibility: macOS 14 or later with Xcode 26 or later
---

# App Store pack

`scripts/asp` is the tool. It builds itself the first time it runs.

```sh
scripts/asp check <folder or files>   # every problem App Store Connect would refuse, and why
scripts/asp specs                     # the sizes Apple accepts
scripts/asp specs --live              # compare them with Apple's pages right now
```

Run `check` on the folder, then explain each error in the user's language and say how to fix it. Do not
guess sizes or limits from memory; `asp specs` prints what Apple publishes, with the date it was checked.
