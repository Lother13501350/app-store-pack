# Changelog

The format follows [Keep a Changelog](https://keepachangelog.com), and versions follow
[Semantic Versioning](https://semver.org).

## [Unreleased]

## [0.1.0] - 2026-12-17

The first release.

### Added

- `/debut`: one command for the whole pack, with the languages after it, recorded on an iPhone or a simulator.
- The README in English and Traditional Chinese.
- `asp check`: screenshots, App Previews and store text against Apple's requirements.
- `asp specs`: the accepted sizes, and `--live` to compare them with Apple's pages.
- `asp shoot`: performs a flow on an installed app while the device or simulator records its own screen. Stops when a
  notification covers the app or a picture in picture video already does, and tries once more when the connection drops.
- Flows can touch beside an element, with `offset`, for games and canvases.
- `asp inspect`: lists what is on an app's screen.
- `asp doctor`: checks that this Mac and the connected device are ready, or a simulator with `--simulator`.
- `asp render`: turns a page designed for one app into screenshots in every language and size, and reports text that is
  cut off, overlaps or is too small.
- `references/screenshots.md`: how to design a set for one app instead of filling in a template.
- `asp preview`: cuts an App Preview from takes by their marks, shortens the pauses, lays designed captions over it,
  mixes music and sounds, and picks the poster frame, in every language.
- `references/previews.md`: how to choose, cut and caption an App Preview.
- `asp pack`: gathers it all in one folder laid out for fastlane, with a page to look through and the steps to upload it.
- `references/review.md`: what App Review looks at that no tool can check.
- `examples/Crumb`: an example app with a demo mode, two flows, a designed screenshot set and an App Preview.

[Unreleased]: https://github.com/Lother13501350/app-store-pack/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/Lother13501350/app-store-pack/releases/tag/v0.1.0
