# Contributing

## Set up

You need macOS 14 or later and Xcode 26 or later. There are no other dependencies.

```sh
git clone https://github.com/Lother13501350/app-store-pack.git
cd app-store-pack
swift test --package-path skills/app-store-pack/tool
```

To try your copy of the skill in Claude Code, start it with `claude --plugin-dir .` from this folder.

## Make a change

1. Branch from `main`: `feat/short-name`, `fix/short-name`, `docs/short-name`.
2. Add or update a test. Anything that records or renders also needs a look at the result.
3. Format: `swift format --in-place --recursive --configuration .swift-format skills/app-store-pack/tool`
4. Open a pull request. Its title is the commit message on `main`, so write it as a
   [Conventional Commit](https://www.conventionalcommits.org): `fix(check): accept JPEG screenshots`.

`main` only takes pull requests whose checks pass.

## Two rules

- **No dependencies.** The people who use this have Xcode and nothing else. A feature that needs another
  download needs a very good reason.
- **Apple's numbers live in one file.** Sizes and limits belong in
  `skills/app-store-pack/tool/Sources/PackKit/Resources/apple-specs.json`, with the date you checked them.

## Releases

Versions follow [Semantic Versioning](https://semver.org). Changes are listed in [CHANGELOG.md](CHANGELOG.md).
