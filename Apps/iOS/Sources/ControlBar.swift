import SwiftUI
import UIKit
import OtoniCore

// MARK: - Manual controls

struct RemoteKeyboard: View {
    let send: (InputEvent) -> Void
    @AppStorage("keyProfile") private var profile = KeyProfile.standard
    @AppStorage("pinnedKeys") private var pinned = ""
    @State private var draft = ""
    @FocusState private var focused: Bool
    @FocusState private var forwarding: Bool
    @State private var keyboardEnabled = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        VStack(spacing: 8) {
            if keyboardEnabled {
                Button {
                    keyboardEnabled = false
                    forwarding = false
                } label: {
                    Label("Keyboard live · Tap to stop", systemImage: "keyboard.fill")
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Palette.mint, in: Capsule())
                }
            }
            HStack(spacing: 8) {
                Menu {
                    Button("Forward physical keyboard") {
                        keyboardEnabled = true
                        focused = false
                        DispatchQueue.main.async { forwarding = true }
                    }
                    Picker("Shortcut row", selection: $profile) {
                        ForEach(KeyProfile.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if !pinned.isEmpty { Button("Unpin all keys") { pinned = "" } }
                    Text("Hold any key to pin it.")
                } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Shortcut row, \(profile.rawValue)")
                TextField("Type on Mac", text: $draft)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit(typeDraft)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 44)
                    .background(Palette.surface, in: Capsule())
                Button("Type", action: typeDraft)
                    .font(.rounded(.subheadline))
                    .frame(minWidth: 64, minHeight: 44)
                    .background(Palette.mint, in: Capsule())
                    .disabled(!canType)
                if focused {
                    Button { focused = false } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("Hide keyboard")
                }
            }
            if draft.utf8.count > 4096 {
                Text("Send up to 4 KB at a time.").font(.footnote)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(profile.keys(pinned: pinned), id: \.self) { key in
                        Button {
                            Haptics.tap(.light)
                            send(key.event)
                        } label: {
                            Text(key.title)
                                .font(.rounded(.subheadline))
                                .padding(.horizontal, 10)
                                .frame(minWidth: 44, minHeight: 44)
                                .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13))
                        }
                        .accessibilityLabel(key.accessibleTitle)
                        .contextMenu {
                            let values = pinned.split(separator: ",").map(String.init)
                            let isPinned = values.contains(key.rawValue)
                            Button(isPinned ? "Unpin" : "Pin to front") {
                                let updated = isPinned ? values.filter { $0 != key.rawValue } : [key.rawValue] + values
                                pinned = updated.joined(separator: ",")
                            }
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Palette.ink)
        .focusable(keyboardEnabled)
        .focused($forwarding)
        .onKeyPress(phases: [.down, .repeat]) { press in
            guard keyboardEnabled, forwarding, !focused, scenePhase == .active else { return .ignored }
            return forward(press)
        }
        .onChange(of: forwarding) { _, enabled in if !enabled { keyboardEnabled = false } }
        .onChange(of: scenePhase) { _, phase in if phase != .active { keyboardEnabled = false } }
        .onDisappear { keyboardEnabled = false }
    }

    private func forward(_ press: KeyPress) -> KeyPress.Result {
        var mods: [OtoniCore.Modifier] = []
        if press.modifiers.contains(.command) { mods.append(.command) }
        if press.modifiers.contains(.control) { mods.append(.control) }
        if press.modifiers.contains(.option) { mods.append(.option) }
        if press.modifiers.contains(.shift) { mods.append(.shift) }
        let key: KeyName
        switch press.key {
        case .escape: key = .named(.escape)
        case .return: key = .named(.return)
        case .tab: key = .named(.tab)
        case .space: key = .named(.space)
        case .delete: key = .named(.delete)
        case .deleteForward: key = .named(.forwardDelete)
        case .leftArrow: key = .named(.left)
        case .rightArrow: key = .named(.right)
        case .upArrow: key = .named(.up)
        case .downArrow: key = .named(.down)
        default:
            guard !press.characters.isEmpty else { return .ignored }
            if mods.isEmpty {
                send(.text(press.characters, submit: false))
                return .handled
            }
            key = .character(String(press.key.character))
        }
        send(.key(key: key, modifiers: mods))
        return .handled
    }

    private var canType: Bool { !draft.isEmpty && draft.utf8.count <= 4096 }

    private func typeDraft() {
        guard canType else { return }
        send(.text(draft, submit: false))
        draft = ""
        Haptics.tap(.light)
    }
}

private extension RemoteKey {
    var title: String {
        switch self {
        case .escape: "Esc"
        case .tab: "Tab"
        case .space: "Space"
        case .delete: "⌫"
        case .enter: "Return"
        case .left: "←"
        case .up: "↑"
        case .down: "↓"
        case .right: "→"
        case .undo: "⌘Z"
        case .redo: "⇧⌘Z"
        case .selectAll: "⌘A"
        case .cut: "⌘X"
        case .copy: "⌘C"
        case .paste: "⌘V"
        case .find: "⌘F"
        case .switchApp: "⌘Tab"
        case .spotlight: "⌘Space"
        case .interrupt: "⌃C"
        case .clearScreen: "⌃L"
        case .lineStart: "⌃A"
        case .lineEnd: "⌃E"
        case .address: "⌘L"
        case .newTab: "⌘T"
        case .reopenTab: "⇧⌘T"
        case .reload: "⌘R"
        case .save: "⌘S"
        case .palette: "⇧⌘P"
        case .quickOpen: "⌘P"
        }
    }

    var accessibleTitle: String {
        switch self {
        case .selectAll: "Select all"
        case .switchApp: "Switch app"
        case .enter: "Return"
        case .clearScreen: "Clear terminal screen"
        case .lineStart: "Start of line"
        case .lineEnd: "End of line"
        case .newTab: "New tab"
        case .reopenTab: "Reopen tab"
        case .quickOpen: "Quick open"
        case .palette: "Command palette"
        default: rawValue.capitalized
        }
    }
}
