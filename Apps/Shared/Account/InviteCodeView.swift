import SwiftUI

/// Shared by the iPhone, iPad and Mac waitlist screens. The code lives only in this view.
struct InviteCodeView: View {
    @ObservedObject private var account = AccountStore.shared
    @FocusState private var focused: Bool
    @State private var expanded = false
    @State private var value = ""
    @State private var error: String?
    private let ink = Color(red: 0.18, green: 0.23, blue: 0.18)
    private let sage = Color(red: 0.32, green: 0.40, blue: 0.28)
    private var code: String { value.uppercased().filter { !$0.isWhitespace && $0 != "-" } }

    var body: some View {
        VStack(spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                error = nil
                value = ""
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "ticket")
                    Text("Have an invite code?")
                    Image(systemName: "chevron.down").font(.caption2.bold())
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .font(.system(.subheadline, design: .rounded, weight: .semibold))
                .foregroundStyle(sage)
                .frame(minHeight: 42)
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                TextField("Enter invite code", text: $value)
                    .focused($focused)
                    .textFieldStyle(.plain)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.characters)
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    #endif
                    .font(.system(.body, design: .monospaced))
                    .foregroundStyle(ink)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14).frame(minHeight: 50)
                    .background(.white.opacity(0.88), in: Capsule())
                    .overlay(Capsule().strokeBorder(sage.opacity(focused ? 0.55 : 0.16)))
                    .privacySensitive()
                    .onChange(of: value) { _, new in
                        error = nil
                        if new.count > 64 { value = String(new.prefix(64)) }
                    }
                    .onAppear { focused = true }
                    .onSubmit(redeem)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button(action: redeem) {
                    Group {
                        if account.busy { ProgressView().controlSize(.small).tint(.white) }
                        else { Text("Redeem").font(.system(.headline, design: .rounded)) }
                    }
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .foregroundStyle(.white)
                    .background(sage.opacity(code.isEmpty ? 0.5 : 1), in: Capsule())
                    .contentShape(Capsule())
                }.buttonStyle(.plain).disabled(code.isEmpty)
            }
        }
        .disabled(account.busy)
    }

    private func redeem() {
        guard !account.busy else { return }
        let input = code
        guard input.count == 16, input.allSatisfy({ "ABCDEFGHJKLMNPQRSTUVWXYZ23456789".contains($0) }) else {
            error = "Enter all 16 letters and numbers from your invite."
            return
        }
        focused = false
        Task { error = await account.redeem(input) }
    }
}
