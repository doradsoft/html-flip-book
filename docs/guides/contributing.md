# Contributing

Thank you for your interest in contributing to Flip Book!

## Development Setup

1. Clone the repository:
   ```bash
   git clone https://github.com/DoradSoft/flip-book.git
   cd flip-book
   ```

2. Install dependencies ([Bun](https://bun.com) is the package manager):
   ```bash
   bun install
   ```

3. Install pre-commit hooks:
   ```bash
   pip install pre-commit
   pre-commit install
   ```

4. Start development:
   ```bash
   bun run dev
   ```

## Platform tests and releases

The web packages share a Bun workspace. Swift Package Manager reads the root `Package.swift` and builds the sources in `swift/`. To work only on Swift, clone the repository and use Xcode directly. The Swift library has no npm dependencies.

```sh
swift test
xcodebuild test -scheme FlipBook -destination 'platform=iOS Simulator,name=iPhone 17'
```

Use an installed simulator for the second command. The portable suite covers navigation and turn state. The simulator suite also exercises UIKit and SwiftUI.

- Pull requests and merge groups validate the affected platforms. Shared CI changes validate both. The required Build check collects the selected results.
- On master, web package changes create a `v*` release. The `cd.yml` workflow uses npm trusted publishing for `html-flip-book-vanilla` and `html-flip-book-react`. Both publishers point to `doradsoft/flip-book` and use the `npm` environment.
- Swift releases use annotated `swift-v0.1.N` tags on tested commits. Pin the commit in Xcode. The unprefixed semantic version series belongs to the web packages.
- A Swift-only change leaves npm and the web demo untouched. A web-only change leaves the Swift release unchanged.

## Web commands

| Task | Command |
|------|---------|
| Build | `bun run build` |
| Unit Tests | `bun run test` |
| E2E Tests | `bun run test:e2e` |
| Lint & Format | `bunx biome check --write .` |
| Generate Docs | `bun run docs` |

## Guidelines

- Follow the existing code style (Biome formatting)
- Write tests for new features
- Add JSDoc comments for public APIs (auto-generates docs)
- Keep commits focused and descriptive

## Bug Fix Workflow (Red-Green TDD)

1. Write a failing test that exposes the bug
2. Verify the test fails
3. Fix the bug
4. Verify the test passes
5. Run the full test suite

## Pull Requests

1. Create a feature branch from `master`
2. Make your changes
3. Bump the version in `package.json`, `base/package.json`, `react/package.json`, and `react/example/package.json` to the same higher version
4. Submit a PR

## License

By contributing, you agree that your contributions will be licensed under the MIT License.
