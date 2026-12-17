import SwiftUI
import OtoniCore

/// A shortcut the user defined for the shortcut row, for example ⌃Space.
struct CustomKey: Codable, Identifiable, Equatable {
    var id = UUID()
    /// A `KeyName.Named` raw value ("space", "f5") or one character ("k").
    var key: String
    var named: Bool
    var modifiers: [OtoniCore.Modifier]
    /// Optional name shown on the button instead of the key symbols.
    var label = ""

    /// Modifier symbols in the order macOS writes them.
    private static let order: [(OtoniCore.Modifier, String)] = [(.function, "fn"), (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]

    var symbols: String {
        let mods = Self.order.filter { modifiers.contains($0.0) }.map(\.1).joined()
        return mods + (named ? Self.title(KeyName.Named(rawValue: key)) : key.uppercased())
    }

    var title: String { label.isEmpty ? symbols : label }

    var event: InputEvent? {
        let mods = Self.order.map(\.0).filter(modifiers.contains)
        if named {
            guard let name = KeyName.Named(rawValue: key) else { return nil }
            return .key(key: .named(name), modifiers: mods)
        }
        guard key.count == 1 else { return nil }
        return .key(key: .character(key.lowercased()), modifiers: mods)
    }

    static func title(_ name: KeyName.Named?) -> String {
        switch name {
        case .escape: "Esc"
        case .return: "Return"
        case .tab: "Tab"
        case .space: "Space"
        case .delete: "⌫"
        case .forwardDelete: "⌦"
        case .up: "↑"
        case .down: "↓"
        case .left: "←"
        case .right: "→"
        case .home: "Home"
        case .end: "End"
        case .pageUp: "Page Up"
        case .pageDown: "Page Down"
        case .none: "?"
        case .some(let other): other.rawValue.uppercased() // f1...f12
        }
    }

    // Stored as one JSON string in UserDefaults.
    static func decode(_ stored: String) -> [CustomKey] {
        (try? JSONDecoder().decode([CustomKey].self, from: Data(stored.utf8))) ?? []
    }

    static func encode(_ keys: [CustomKey]) -> String {
        (try? JSONEncoder().encode(keys)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }
}

/// Add, reorder and remove custom shortcuts.
struct CustomKeysEditor: View {
    @AppStorage("customKeys") private var stored = "[]"
    @Environment(\.dismiss) private var dismiss

    @State private var modifiers: Set<OtoniCore.Modifier> = []
    @State private var useCharacter = true
    @State private var character = ""
    @State private var named = KeyName.Named.space
    @State private var label = ""

    private var keys: [CustomKey] { CustomKey.decode(stored) }

    private var draft: CustomKey? {
        let key = useCharacter ? String(character.trimmingCharacters(in: .whitespaces).prefix(1)) : named.rawValue
        guard !key.isEmpty else { return nil }
        // A bare letter is what the keyboard already does; a shortcut needs a modifier or a named key.
        guard !useCharacter || !modifiers.isEmpty else { return nil }
        return CustomKey(key: key, named: !useCharacter, modifiers: Array(modifiers), label: label.trimmingCharacters(in: .whitespaces))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("New shortcut") {
                    HStack(spacing: 8) {
                        modifier(.control, "⌃")
                        modifier(.option, "⌥")
                        modifier(.shift, "⇧")
                        modifier(.command, "⌘")
                        modifier(.function, "fn")
                    }
                    Picker("Key", selection: $useCharacter) {
                        Text("Letter or symbol").tag(true)
                        Text("Named key").tag(false)
                    }
                    .pickerStyle(.segmented)
                    if useCharacter {
                        TextField("One character, for example K", text: $character)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    } else {
                        Picker("Named key", selection: $named) {
                            ForEach(KeyName.Named.allCases, id: \.self) { Text(CustomKey.title($0)).tag($0) }
                        }
                    }
                    TextField("Name (optional)", text: $label)
                    Button {
                        guard let draft else { return }
                        stored = CustomKey.encode(keys + [draft])
                        modifiers = []
                        character = ""
                        label = ""
                    } label: {
                        Text(draft.map { "Add \($0.symbols)" } ?? "Add")
                    }
                    .disabled(draft == nil)
                }
                Section {
                    if keys.isEmpty {
                        Text("No custom shortcuts yet.").foregroundStyle(.secondary)
                    }
                    ForEach(keys) { key in
                        HStack {
                            Text(key.symbols).font(.rounded(.body))
                            if !key.label.isEmpty { Text(key.label).foregroundStyle(.secondary) }
                        }
                    }
                    .onDelete { offsets in
                        var all = keys
                        all.remove(atOffsets: offsets)
                        stored = CustomKey.encode(all)
                    }
                    .onMove { from, to in
                        var all = keys
                        all.move(fromOffsets: from, toOffset: to)
                        stored = CustomKey.encode(all)
                    }
                } header: {
                    Text("Your shortcuts")
                } footer: {
                    Text("They show first in the shortcut row. Swipe to delete, or use Edit to reorder.")
                }
            }
            .navigationTitle("Custom shortcuts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { EditButton() }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
            }
        }
    }

    private func modifier(_ value: OtoniCore.Modifier, _ symbol: String) -> some View {
        let on = modifiers.contains(value)
        return Button {
            if on { modifiers.remove(value) } else { modifiers.insert(value) }
        } label: {
            Text(symbol)
                .font(.rounded(.headline))
                .frame(maxWidth: .infinity, minHeight: 40)
                .foregroundStyle(on ? .white : Palette.ink)
                .background(on ? Palette.sageDeep : Palette.surface, in: RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(value.rawValue.capitalized)
        .accessibilityValue(on ? "On" : "Off")
    }
}
