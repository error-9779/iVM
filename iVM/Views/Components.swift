import SwiftUI

/// Small shared pieces: the status dot, the spec chips, the QEMU key bar and
/// the empty state.
struct StatusDot: View {
    let state: MachineSession.State

    private var color: Color {
        switch state {
        case .running: return Theme.mint
        case .paused: return Color.orange
        case .halted: return Color.red.opacity(0.85)
        case .stopped: return Color.secondary.opacity(0.5)
        }
    }

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: 7, height: 7)
            .overlay {
                if state.isRunning {
                    Circle()
                        .stroke(color.opacity(0.35), lineWidth: 4)
                        .scaleEffect(1.9)
                }
            }
    }
}

struct SpecChip: View {
    let systemImage: String
    let text: String

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(Theme.field, in: Capsule())
    }
}

struct EmptyLibraryView: View {
    let action: () -> Void
    /// Opens the OS tiles. Optional so a caller without a tiles screen keeps
    /// the single button.
    var tileAction: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 18) {
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(Theme.card)
                    .frame(width: 96, height: 96)
                Image(systemName: "shippingbox")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(
                        LinearGradient(
                            colors: [Theme.mint, Theme.mintDeep],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }

            VStack(spacing: 6) {
                Text("No machines yet")
                    .font(.system(size: 20, weight: .semibold, design: .rounded))
                Text("A machine is a CPU, some memory and an image to boot. iVM brings its own interpreter, so the first one is instant.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button(action: action) {
                Label("Create your first machine", systemImage: "plus")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Theme.mint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .foregroundStyle(Color.black.opacity(0.85))
            }
            .buttonStyle(.plain)
            .padding(.top, 4)

            if let tileAction = tileAction {
                Button(action: tileAction) {
                    Label("Or pick a free OS tile", systemImage: "square.grid.2x2")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.mint)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Theme.field, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(22)
        .cardSurface()
    }
}

extension QEMUFirmware {
    /// Picker title, shared by the create flow, Settings and the test screen.
    var title: String {
        switch self {
        case .uefi: return "UEFI (EDK2)"
        case .bios: return "BIOS (SeaBIOS)"
        }
    }

    /// One line that helps pick the firmware for the attached ISO.
    var detail: String {
        switch self {
        case .uefi:
            return "For media that only boots under UEFI, such as Windows 10/11 and recent Linux ISOs. Edk2 runs from pflash; boot entries persist in efivars.fd."
        case .bios:
            return "For older media such as FreeDOS and Windows XP. SeaBIOS is enough for a BIOS-only installer."
        }
    }
}

struct SectionTitle: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .tracking(0.8)
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

/// The key bar shared by the QEMU console and the x86 engine test screen.
/// Installers and UEFI menus are keyboard-driven, so it sends the special keys
/// the RFB client supports, with latched modifiers applied to each press.
struct QEMUKeyBar: View {
    let remote: RemoteSession
    @Binding var modifiers: Set<RemoteModifier>

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(RemoteModifier.ordered) { modifier in
                    Button {
                        if modifiers.contains(modifier) {
                            modifiers.remove(modifier)
                        } else {
                            modifiers.insert(modifier)
                        }
                    } label: {
                        Text(modifier.label)
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .foregroundStyle(modifiers.contains(modifier) ? Color.black.opacity(0.85) : Theme.consoleText.opacity(0.9))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                modifiers.contains(modifier) ? Theme.mint : Color.white.opacity(0.06),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(modifier.name)
                }

                Rectangle()
                    .fill(Color.white.opacity(0.10))
                    .frame(width: 1, height: 20)
                    .padding(.horizontal, 2)

                key("esc", RemoteKeysym.escape)
                key("tab", RemoteKeysym.tab)
                key("⌫", RemoteKeysym.backspace)
                key("del", RemoteKeysym.delete)
                key("⏎", RemoteKeysym.return)
                key("←", RemoteKeysym.left)
                key("↑", RemoteKeysym.up)
                key("↓", RemoteKeysym.down)
                key("→", RemoteKeysym.right)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(Theme.consoleChrome.opacity(0.75))
    }

    private func key(_ label: String, _ keysym: UInt32) -> some View {
        Button {
            remote.sendKey(keysym: keysym, modifiers: modifiers)
        } label: {
            Text(label)
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(Theme.consoleText.opacity(0.9))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}
