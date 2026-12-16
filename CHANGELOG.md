# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com), and versions follow
[Semantic Versioning](https://semver.org).

## [Unreleased]

### Added

- `asp check`: screenshots, App Previews and store text against Apple's requirements.
- `asp specs`: the accepted sizes, and `--live` to compare them with Apple's pages.
- `asp shoot`: performs a flow on an installed app while the device or simulator records its own screen. Stops when a
  notification covers the app, and tries once more when the connection drops.
- `asp inspect`: lists what is on an app's screen.
- `asp doctor`: checks that this Mac and the connected device are ready.
- `examples/Crumb`: an example app with a demo mode and two flows.
