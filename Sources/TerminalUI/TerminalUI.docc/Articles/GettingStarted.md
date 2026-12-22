# Getting Started

The hands-on path: install, run something real, then build your own.

If you'd rather type than read, this page is yours. Ten minutes from here
you can have the package installed and the first tutorial open next to a
running app:

1. Install below (two minutes).
2. Then go straight to <doc:BuildATaskList> — every step is a complete
   program with a rendered preview, and reference pages open in a side
   panel so you never leave the steps.
3. When you want the second layer — input, focus rules, the mouse —
   continue with <doc:AddInputAndTheMouse>.

Prefer to understand the machine first? The architecture articles under
<doc:ArchitecturalModels> are the reading path; this page will still be
here when you want your hands on it.

## Requirements

- Swift 6.2 or newer
- macOS 15+ or Linux

## Install

Add TerminalUI to your `Package.swift`:

```swift
// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "YourApp",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(url: "https://github.com/dardevelin/terminal-ui", from: "2.15.0"),
    ],
    targets: [
        .executableTarget(
            name: "YourApp",
            dependencies: [
                .product(name: "TerminalUI", package: "terminal-ui"),
            ]
        ),
    ]
)
```

## Your first TUI

Create `Sources/YourApp/CounterApp.swift`:

```swift
import Observation
import TerminalUI

@Observable
final class Counter {
    var value = 0
}

// The framework calls onEvent and content() on the main thread; file-scope
// state with nonisolated(unsafe) is the pattern the bundled examples use.
nonisolated(unsafe) let state = Counter()

@main
struct CounterApp: TerminalAppProtocol {
    static func onEvent(_ event: TerminalEvent) -> Bool {
        if case .key(let k) = event {
            switch k.key {
            case .character("+"): state.value += 1
            case .character("-"): state.value -= 1
            case .character("q"), .escape: return false  // quit
            default: break
            }
        }
        return true
    }

    static func content() -> some TerminalView {
        VStack {
            Text("Counter").bold()
            Divider()
            Text("value = \(state.value)")
            Text("  +/-: change   q: quit").foreground(.gray)
        }
    }
}
```

Run it:

```bash
swift run YourApp
```

Press `+`, `-`, `q`. That's the full programming model.

`onEvent(_:)` runs on the main actor, and so should every change to state a
view reads. A change made on another thread is safe but can be missed; hand
the result of background work back with `await MainActor.run { … }` (see
<doc:KnownIssues>).

## What's next

- Explore the full API catalog via `swift run Storybook` in the TerminalUI repo
  (a page for every public API, each with a live preview).
- Learn the framework's architecture: <doc:ArchitecturalModels>, <doc:UnderstandingTheAttributeGraph>, <doc:Layering>.
- Look at `Examples/Demo` in the TerminalUI repo for a 12-tab feature showcase.
