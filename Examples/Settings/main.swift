import Foundation
import Observation
import TerminalUI

// A settings screen — the composite that `Picker` existed to make buildable.
//
// The point of this example is idiom, not feature count: a picker, a toggle
// and a text field sit side by side, Tab moves between them, and each one is
// driven by a binding into the same `@Observable` model. If any of those needed
// a special case to work next to the others, this is where it would show.
//
// The model reaches the screen as SwiftUI passes one: the app puts it in the
// environment with `.environment(settings)`, the screen reads it by its type,
// and `@Bindable` makes the controls' bindings into its properties.

enum Theme: String, CaseIterable, Hashable, Identifiable {
    case light, dark, auto
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum Density: String, CaseIterable, Hashable, Identifiable {
    case compact, cozy, comfortable
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

@Observable
final class SettingsModel {
    var theme: Theme = .dark
    var density: Density = .cozy
    var editor: String = "vim"
    var telemetry: Bool = false
    var autosave: Bool = true
}

/// Top-level singleton — Storybook / Demo / GitClient pattern. Safe because
/// all reads happen on @MainActor at body-eval time.
nonisolated(unsafe) let settings = SettingsModel()

struct SettingsScreen: TerminalView {
    @TerminalEnvironment(SettingsModel.self) private var model

    var body: some TerminalView {
        @Bindable var model = model
        VStack {
            Text(" Settings ").bold()
            Divider()

            // Segmented reads as a row of mutually exclusive choices — the
            // right shape for a short, flat option set.
            Picker("Theme   ", selection: $model.theme) {
                ForEach(Theme.allCases) { theme in
                    Text(theme.title).tag(theme)
                }
            }
            .pickerStyle(.segmented)

            // The same option set, collapsed. Dropdown suits a settings row
            // where the current value matters more than the alternatives.
            Picker("Density ", selection: $model.density) {
                ForEach(Density.allCases) { density in
                    Text(density.title).tag(density)
                }
            }
            .pickerStyle(.dropdown)

            Divider()

            Toggle("Telemetry", isOn: $model.telemetry)
            Toggle("Autosave ", isOn: $model.autosave)

            Divider()

            HStack {
                Text("Editor   ")
                TextInput(text: $model.editor)
            }

            Divider()
            summary
            Text("Tab / Shift-Tab move · arrows choose · Ctrl-C quits")
                .foreground(.gray)
        }
        .padding(1)
    }

    /// Echoes the live model so the example proves the bindings actually
    /// commit, rather than only that the controls render.
    private var summary: some TerminalView {
        VStack {
            Text("theme=\(model.theme.rawValue)  density=\(model.density.rawValue)")
                .foreground(.cyan)
            Text("editor=\(model.editor)  telemetry=\(model.telemetry)  autosave=\(model.autosave)")
                .foreground(.cyan)
        }
    }
}

@main
struct SettingsApp: TerminalAppProtocol {
    /// A settings screen is idle between keypresses, so it renders on demand
    /// and costs nothing while the user reads it.
    static var renderMode: RenderMode { .onDemand }

    static func content() -> some TerminalView {
        SettingsScreen().environment(settings)
    }

    static func onEvent(_ event: TerminalEvent) -> Bool {
        // The framework default quits on bare `q` and Escape, both of which a
        // settings screen needs: `q` is a legitimate character for the editor
        // field, and Escape closes an open dropdown.
        if case .key(let key) = event,
           key.key == .character("c"), key.modifiers.contains(.ctrl) {
            return false
        }
        return true
    }
}
