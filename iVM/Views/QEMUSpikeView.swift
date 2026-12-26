import Combine
import SwiftUI
import UIKit

/// The x86 engine spike: starts UTM's QEMU in-process with the chosen installer
/// ISO and virtual disk, then draws the local VNC server it exposes through
/// iVM's own RFB client.
///
/// QEMU runs behind `MachineSession`, the same control path an x86-64 library
/// machine uses: the session checks the memory budget and the once-per-launch
/// rule, starts QEMU, mirrors its state, connects and retries the loopback VNC
/// link, and watches for a silent VNC session. The screen adds only the Boot
/// media picker, a short 512 MB launch and the log panel.
struct QEMUSpikeView: View {
    /// One session per visit, kept by SwiftUI. `QEMUSpikeScreen` reads its
    /// `RemoteSession` from this same instance, so a body re-evaluation never
    /// observes a discarded session.
    @StateObject private var session = QEMUSpikeView.makeSession()

    var body: some View {
        QEMUSpikeScreen(session: session)
    }

    /// The launch for this run: the media and firmware picked on the Boot
    /// media panel, 512 MB of RAM, and the spike's own log files at the top of
    /// `Documents/`. QEMU reads them once, when `qemu_init` runs.
    private static func makeSession() -> MachineSession {
        let media = QEMUSpikeMedia.shared
        return MachineSession(
            specProvider: {
                var spec = MachineSpec()
                spec.mode = .emulate
                spec.architecture = .x86_64
                spec.memoryMB = 512
                spec.firmware = media.firmware
                return spec
            },
            bootImage: { nil },
            qemuLaunch: {
                QEMUEngine.Launch(
                    name: "iVM x86 engine spike",
                    memoryMB: 512,
                    iso: media.attachedISOURL,
                    disk: media.attachedDiskURL,
                    firmware: media.firmware,
                    uefiVars: media.firmware == .uefi ? media.varsURL : nil,
                    logDirectory: nil
                )
            }
        )
    }
}

/// The spike's screen, observing the session kept by `QEMUSpikeView`.
private struct QEMUSpikeScreen: View {
    @ObservedObject private var engine = QEMUEngine.shared
    @ObservedObject private var media = QEMUSpikeMedia.shared
    @ObservedObject private var session: MachineSession
    @ObservedObject private var remote: RemoteSession
    @State private var log = ""
    @State private var keyboardTrigger = 0
    @State private var keyboardUp = false
    @State private var modifiers: Set<RemoteModifier> = []

    init(session: MachineSession) {
        _session = ObservedObject(wrappedValue: session)
        _remote = ObservedObject(wrappedValue: session.remote)
    }

    var body: some View {
        ZStack {
            Theme.consoleBackground.ignoresSafeArea()
            VStack(spacing: 0) {
                statusStrip
                if engine.hasStarted {
                    screen
                    if remote.state.isConnected {
                        QEMUKeyBar(remote: remote, modifiers: $modifiers)
                    }
                } else {
                    QEMUSpikeMediaPanel(media: media)
                }
                controls
                logPanel
            }

            if engine.state.isRunning {
                KeyCapture(
                    activation: keyboardTrigger,
                    onText: { remote.sendText($0, modifiers: modifiers) },
                    onDelete: { remote.sendKey(keysym: RemoteKeysym.backspace, modifiers: modifiers) },
                    onReturn: { remote.sendKey(keysym: RemoteKeysym.return, modifiers: modifiers) }
                )
                .frame(width: 1, height: 1)
                .opacity(0.02)
                .allowsHitTesting(false)
            }
        }
        .navigationTitle("x86 engine (TCI)")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(action: toggleKeyboard) {
                    Image(systemName: keyboardUp ? "keyboard.chevron.compact.down" : "keyboard")
                        .foregroundStyle(.white)
                }
                .disabled(!engine.state.isRunning)
                .accessibilityLabel(keyboardUp ? "Hide keyboard" : "Show keyboard")
            }
        }
        .onAppear {
            media.refresh()
            // Returning to the screen reconnects to the VNC server that is
            // already running. QEMU starts only from the Start button, so the
            // media can be chosen before it reads its command line.
            if engine.hasStarted {
                session.connectScreen()
            }
        }
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { _ in
            log = session.qemuLogTail()
            session.screenTick()
        }
        .onDisappear {
            session.disconnectScreen()
        }
    }

    // MARK: - Status

    private var statusStrip: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(engine.state.isRunning ? Theme.mint : Color.orange)
                .frame(width: 7, height: 7)
            Text(statusText)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.consoleText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            if remote.state.isConnected {
                Text("VNC \(remote.sizeText)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(Theme.consoleDim)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(Color.black.opacity(0.35))
    }

    /// The session's halt reason when it has one (the memory budget check or
    /// QEMU's failure mirrored by the session); otherwise QEMU's own label.
    private var statusText: String {
        if case .halted(let reason) = session.state {
            return reason
        }
        return engine.state.label
    }

    // MARK: - Screen

    @ViewBuilder
    private var screen: some View {
        if let frame = remote.frame {
            RemoteCanvas(
                image: frame,
                scaleToFit: true,
                allowsInput: true,
                onPointer: { point, buttons in
                    remote.sendPointer(x: Int(point.x), y: Int(point.y), buttons: buttons)
                },
                onClick: { point, button in
                    remote.click(at: point, button: button)
                },
                onScroll: { point, button in
                    remote.click(at: point, button: button)
                }
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 12) {
                Image(systemName: "display.trianglebadge.exclamationmark")
                    .font(.system(size: 34, weight: .light))
                    .foregroundStyle(Theme.consoleDim)
                Text(remote.state.failureMessage ?? "Waiting for QEMU's VNC frame")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Theme.consoleDim)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)
                if engine.state.isRunning {
                    Button(remote.state.isBusy ? "Connecting…" : "Connect the screen") {
                        session.reconnectScreen()
                    }
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.mint)
                    .disabled(remote.state.isBusy)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Controls

    private var controls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    startEngine()
                } label: {
                    Label(engine.hasStarted ? "Engine started" : "Start engine", systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SpikeButtonStyle(filled: true))
                .disabled(engine.hasStarted || media.isBusy)

                Button {
                    session.reconnectScreen()
                } label: {
                    Label("Connect", systemImage: "rectangle.connected.to.line.below")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(SpikeButtonStyle(filled: false))
                .disabled(!engine.state.isRunning)
            }
            Text("\(media.summary) · TCI interpreter, no JIT. QEMU keeps running until iVM is closed.")
                .font(.system(size: 10, weight: .regular, design: .rounded))
                .foregroundStyle(Theme.consoleDim)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    // MARK: - Log

    private var logPanel: some View {
        VStack(spacing: 0) {
            HStack {
                Text("QEMU LOG")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .tracking(1.2)
                    .foregroundStyle(Theme.consoleDim)
                Spacer()
                if !log.isEmpty {
                    Button {
                        UIPasteboard.general.string = log
                    } label: {
                        Text("Copy")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(Theme.mint)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)

            ScrollView {
                Text(log.isEmpty ? "No log yet." : log)
                    .font(.system(size: 9, weight: .regular, design: .monospaced))
                    .foregroundStyle(Theme.consoleDim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(14)
            }
        }
        .frame(height: 150)
        .background(Color.black.opacity(0.28))
    }

    // MARK: - Actions

    private func startEngine() {
        guard !engine.hasStarted, !media.isBusy else { return }
        media.errorMessage = nil
        // UEFI needs its writable settings file before qemu_init opens it.
        if media.firmware == .uefi, !media.prepareVarsStore() { return }
        // The session starts QEMU with the media above and connects the screen
        // with its own VNC retry once the engine reports it is running.
        session.start()
    }

    private func toggleKeyboard() {
        if keyboardUp {
            UIApplication.shared.sendAction(
                #selector(UIResponder.resignFirstResponder),
                to: nil,
                from: nil,
                for: nil
            )
            keyboardUp = false
        } else {
            keyboardTrigger += 1
            keyboardUp = true
        }
    }
}

private struct SpikeButtonStyle: ButtonStyle {
    var filled: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(filled ? Theme.consoleBackground : Theme.consoleText)
            .padding(.vertical, 11)
            .background(
                filled ? Theme.mint : Color.white.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
