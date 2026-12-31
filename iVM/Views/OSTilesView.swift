import SwiftUI

/// The OS tiles: a short list of free systems iVM can download and boot in one
/// tap. A tap downloads the ISO, checks its size and SHA-256, creates an
/// x86-64 machine in the library and opens its console, which starts QEMU.
struct OSTilesView: View {
    @EnvironmentObject private var library: VMLibrary
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var engine = QEMUEngine.shared
    @StateObject private var installer = OSTileInstaller()
    /// Called when the user picks a bring-your-own-ISO system, with the
    /// firmware its ISO boots under; the library closes this sheet and opens
    /// the create flow with x86-64 and that firmware preselected.
    private let onOpenCreate: (QEMUFirmware) -> Void
    /// The machine whose console is open after a finished install.
    @State private var runningMachine: VirtualMachine? = nil

    init(onOpenCreate: @escaping (QEMUFirmware) -> Void = { _ in }) {
        self.onOpenCreate = onOpenCreate
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    intro
                    if engine.hasStarted {
                        engineNotice
                    }
                    ForEach(OSTileCatalog.tiles) { tile in
                        tileCard(tile)
                    }
                    otherSystemsSection
                    footer
                }
                .padding(.horizontal, Theme.inset)
                .padding(.top, 6)
                .padding(.bottom, 28)
            }
            .background(Theme.canvas.ignoresSafeArea())
            .navigationTitle("OS tiles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .disabled(installer.phase.isBusy)
                }
            }
            .interactiveDismissDisabled(installer.phase.isBusy)
            .onChange(of: installer.phase) { phase in
                guard phase == .ready, let machine = installer.machine else { return }
                runningMachine = machine
            }
            .onDisappear {
                // Closing the sheet (including a file opened from Files that
                // replaces it) stops a download instead of leaving it running
                // toward a machine nobody asked to see.
                installer.cancel()
            }
            .sheet(item: $runningMachine) { machine in
                NavigationStack {
                    ConsoleScreen(machine: machine, startsAutomatically: true)
                        .toolbar {
                            ToolbarItem(placement: .navigationBarLeading) {
                                Button("Close") { runningMachine = nil }
                            }
                        }
                }
                .environmentObject(library)
            }
        }
    }

    // MARK: - Header and footer

    private var intro: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("One tap: iVM downloads a free OS, checks its SHA-256, builds an x86-64 machine and opens its screen. The guest has no network adapter and QEMU runs on its slow TCI interpreter, so boot takes a while.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("QEMU can start only once per app launch. The tiles below download free systems in one tap. The other PC systems under them need your own ISO (Windows, ReactOS) or cannot run on this machine (macOS, ChromeOS, OpenHarmony, Horizon OS). Any other bootable x86-64 ISO goes through the create flow too; FreeDOS and KolibriOS ship as archives, so unpack theirs first.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 4)
    }

    private var engineNotice: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
                .padding(.top, 2)
            Text("QEMU has already started once this app launch. Close and reopen iVM to start a tile; a new download would stop at the console.")
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(15)
        .cardSurface()
    }

    private var footer: some View {
        Text("ISOs come from \(OSTileCatalog.tiles.map(\.source).joined(separator: ", ")), at pinned versions. The app checks each file's exact size and SHA-256 before it makes a machine.")
            .font(.caption2)
            .foregroundStyle(.tertiary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 4)
    }

    // MARK: - Other PC systems

    private var otherSystemsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Other PC systems")
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.primary)
                Text("iVM cannot download these itself. Each card says what you can do.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 2)
            .padding(.top, 10)
            ForEach(OSOtherSystemCatalog.systems) { system in
                otherCard(system)
            }
        }
    }

    private func otherCard(_ system: OSOtherSystem) -> some View {
        let bringsOwnISO = system.opensCreateFlow
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(bringsOwnISO ? Theme.mint.opacity(0.16) : Color.secondary.opacity(0.12))
                    Image(systemName: system.symbol)
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(bringsOwnISO ? Theme.mintDeep : Color.secondary)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(system.name)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(system.tagline)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(system.availability.badge)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Text(system.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let firmware = system.createFirmware {
                Button {
                    onOpenCreate(firmware)
                } label: {
                    Label("Open create flow", systemImage: "plus.circle")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                        .background(Theme.mint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .foregroundStyle(Color.black.opacity(0.85))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Open the create flow for \(system.name)")
                .accessibilityHint("x86-64 and \(firmware.title) are preselected. Attach your own installer ISO on the media page.")
            }
            Link(destination: system.infoURL) {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 12, weight: .semibold))
                    Text(system.infoLabel)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(Theme.mintDeep)
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("\(system.infoLabel) for \(system.name)")
        }
        .padding(15)
        .cardSurface()
    }

    // MARK: - Tiles

    private func tileCard(_ tile: OSTile) -> some View {
        let active = installer.tile?.id == tile.id && installer.phase.isBusy
        let locked = engine.hasStarted
        let buttonTitle: String
        if active {
            buttonTitle = "Installing…"
        } else if locked {
            buttonTitle = "QEMU already started"
        } else {
            buttonTitle = "Download & start"
        }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Theme.mint.opacity(0.16))
                    Image(systemName: tile.symbol)
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(Theme.mintDeep)
                }
                .frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tile.name)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text(tile.tagline)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Text(tile.sizeText)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Text(tile.detail)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                SpecChip(systemImage: "pc", text: "x86-64")
                SpecChip(systemImage: "memorychip", text: "\(tile.memoryMB) MB")
                SpecChip(systemImage: "opticaldisc", text: tile.firmware.name)
                Spacer(minLength: 0)
            }
            Button {
                installer.install(tile, in: library)
            } label: {
                Label(buttonTitle, systemImage: "arrow.down.circle")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Theme.mint, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .foregroundStyle(Color.black.opacity(0.85))
            }
            .buttonStyle(.plain)
            .disabled(installer.phase.isBusy || locked)
            .opacity((installer.phase.isBusy && !active) || locked ? 0.4 : 1)
            .accessibilityLabel("Download and start \(tile.name)")

            // Progress, Cancel and errors sit inside the tapped tile's card so
            // they are visible without scrolling the list.
            if installer.tile?.id == tile.id {
                tileFeedback(tile)
            }
        }
        .padding(15)
        .cardSurface()
    }

    @ViewBuilder
    private func tileFeedback(_ tile: OSTile) -> some View {
        switch installer.phase {
        case .downloading(let received, let expectedBytes):
            let expected = expectedBytes > 0 ? expectedBytes : tile.isoBytes
            let total = max(expected, 1)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Downloading \(tile.name)")
                        .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                    Spacer()
                    Text("\(QEMUSpikeMedia.byteText(received)) of \(QEMUSpikeMedia.byteText(expected))")
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: Double(min(max(received, 0), total)), total: Double(total))
                Text("Keep iVM open. The ISO goes straight into the new machine's folder.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button("Cancel download", role: .cancel) {
                    installer.cancel()
                }
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.red)
            }
            .padding(.top, 2)
        case .verifying:
            HStack(spacing: 10) {
                ProgressView()
                Text("Checking the download (size and SHA-256)…")
                    .font(.system(size: 12.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .padding(.top, 2)
        case .failed(let message):
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.top, 2)
                    Text(message)
                        .font(.footnote)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button("Dismiss") {
                    installer.clearFailure()
                }
                .font(.system(size: 13, weight: .semibold, design: .rounded))
            }
            .padding(.top, 2)
        case .idle, .ready:
            EmptyView()
        }
    }
}
