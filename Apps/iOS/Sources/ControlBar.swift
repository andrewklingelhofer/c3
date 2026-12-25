import SwiftUI
import UIKit
import OtoniCore

// MARK: - Manual controls

struct RemoteKeyboard: View {
    let send: (InputEvent) -> Void
    /// Bring up the on-screen keyboard as soon as the panel shows (large layouts, where it has room).
    var autoFocus = false
    @AppStorage("keyProfile") private var profile = KeyProfile.standard
    @AppStorage("pinnedKeys") private var pinned = ""
    @AppStorage("customKeys") private var customKeys = "[]"
    @State private var editingKeys = false
    /// Which ends of the shortcut row have more keys to scroll to.
    @State private var moreKeys = MoreKeys()
    @State private var draft = ""
    /// Send each key to the Mac as it is typed, instead of a line at a time with the Type button.
    @AppStorage("liveTyping") private var live = true
    /// Live typing: the text the Mac has received from the field so far.
    @State private var mirrored = ""
    /// Live typing keeps this invisible character at the start of the field, so Backspace still registers
    /// when the field looks empty.
    private static let anchor = "\u{200B}"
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
                    Toggle("Send keys as you type", isOn: $live)
                    Button("Custom shortcuts…") { editingKeys = true }
                    Picker("Shortcut row", selection: $profile) {
                        ForEach(KeyProfile.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    if !pinned.isEmpty { Button("Unpin all keys") { pinned = "" } }
                    Text("Hold any key to pin it.")
                } label: {
                    Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Shortcut row, \(profile.rawValue)")
                TextField(live ? "" : "Type on Mac", text: $draft)
                    .focused($focused)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.send)
                    .onSubmit {
                        guard live else { return typeDraft() }
                        send(.key(key: .named(.return), modifiers: []))
                        resetLive()
                        // Return closes the keyboard; keep typing.
                        DispatchQueue.main.async { focused = true }
                    }
                    .onChange(of: draft) { _, new in if live { mirror(new) } }
                    .padding(.horizontal, live ? 0 : 14)
                    .frame(minHeight: live ? 0 : 44)
                    .background(Palette.surface.opacity(live ? 0 : 1), in: Capsule())
                    // Live typing needs the field only to hold the keyboard: keep it, but out of sight.
                    .frame(width: live ? 1 : nil, height: live ? 1 : nil)
                    .clipped()
                    .opacity(live ? 0.02 : 1)
                    .accessibilityHidden(live)
                if live { shortcutRow }
                if !live {
                    Button("Type", action: typeDraft)
                        .font(.rounded(.subheadline))
                        .frame(minWidth: 64, minHeight: 44)
                        .background(Palette.mint, in: Capsule())
                        .disabled(!canType)
                }
                if focused || live {
                    Button { focused.toggle() } label: {
                        Image(systemName: focused ? "keyboard.chevron.compact.down" : "keyboard")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel(focused ? "Hide keyboard" : "Show keyboard")
                }
            }
            if draft.utf8.count > 4096 {
                Text("Send up to 4 KB at a time.").font(.footnote)
            }
            if !live { shortcutRow }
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
        .sheet(isPresented: $editingKeys) { CustomKeysEditor().preferredColorScheme(.dark) }
        .onAppear {
            if live { resetLive() }
            if autoFocus { focused = true }
        }
        .onChange(of: live) { _, on in
            if on { resetLive() } else { draft = "" }
        }
    }

    private var shortcutRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(CustomKey.decode(customKeys)) { key in
                    Button {
                        Haptics.tap(.light)
                        if let event = key.event { send(event) }
                    } label: {
                        Text(key.title)
                            .font(.rounded(.subheadline))
                            .padding(.horizontal, 10)
                            .frame(minWidth: 44, minHeight: 44)
                            .background(Palette.surface, in: RoundedRectangle(cornerRadius: 13))
                    }
                    .accessibilityLabel(key.label.isEmpty ? key.symbols : "\(key.label), \(key.symbols)")
                    .contextMenu {
                        Button("Edit custom shortcuts…") { editingKeys = true }
                        Button("Remove", role: .destructive) {
                            customKeys = CustomKey.encode(CustomKey.decode(customKeys).filter { $0.id != key.id })
                        }
                    }
                }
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
        .onScrollGeometryChange(for: MoreKeys.self) { row in
            MoreKeys(leading: row.visibleRect.minX > 1,
                     trailing: row.visibleRect.maxX < row.contentSize.width - 1)
        } action: { _, more in
            withAnimation(.easeOut(duration: 0.15)) { moreKeys = more }
        }
        .mask {
            HStack(spacing: 0) {
                LinearGradient(colors: [.black.opacity(moreKeys.leading ? 0 : 1), .black],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
                Color.black
                LinearGradient(colors: [.black, .black.opacity(moreKeys.trailing ? 0 : 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
            }
        }
        // On a closed iPhone Duo the controls reach into the side safe area, and the row would scroll on
        // through it, under the keyboard button.
        .clipped()
        .contentShape(Rectangle())  // the hidden part must not take touches either
    }

    private struct MoreKeys: Equatable {
        var leading = false
        var trailing = false
    }

    // MARK: Live typing

    private func resetLive() {
        mirrored = ""
        draft = Self.anchor
    }

    /// Sends the Mac the difference between what it has and what the field holds now: Backspace for what
    /// was removed, then the new characters.
    private func mirror(_ text: String) {
        let body = text.replacingOccurrences(of: Self.anchor, with: "")
        if !text.hasPrefix(Self.anchor) {
            // Backspace in a field that looks empty removes the anchor.
            if body == mirrored, mirrored.isEmpty { send(.key(key: .named(.delete), modifiers: [])) }
            draft = Self.anchor + body
        }
        guard body != mirrored else { return }
        let old = Array(mirrored), new = Array(body)
        var same = 0
        while same < old.count, same < new.count, old[same] == new[same] { same += 1 }
        for _ in same..<old.count { send(.key(key: .named(.delete), modifiers: [])) }
        if same < new.count { send(.text(String(new[same...]), submit: false)) }
        mirrored = body
        // Keep the field short; the Mac already has the text.
        if body.count > 120 { resetLive() }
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
