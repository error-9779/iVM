import Combine
import CryptoKit
import Foundation

/// Why a tile could not be downloaded or installed, in words the screen shows.
enum OSTileError: LocalizedError, Equatable {
    case noSpace(needed: Int64, available: Int64)
    case sizeMismatch(expected: Int64, got: Int64)
    case checksumMismatch
    case http(Int)
    case download(String)
    case io(String)

    var errorDescription: String? {
        switch self {
        case .noSpace(let needed, let available):
            return "This tile needs \(QEMUSpikeMedia.byteText(needed)) free, but the phone has only \(QEMUSpikeMedia.byteText(available)) free."
        case .sizeMismatch(let expected, let got):
            return "The download is \(got) bytes; this tile expects \(expected). Nothing was installed."
        case .checksumMismatch:
            return "The download does not match the tile's SHA-256. Nothing was installed."
        case .http(let code):
            return "The download server answered with status \(code)."
        case .download(let why):
            return "The download failed: \(why)"
        case .io(let why):
            return "The downloaded file could not be installed: \(why)"
        }
    }
}

/// Installs one OS tile: downloads the tile's ISO, checks its byte count and
/// SHA-256, then builds an x86-64 library machine around it (the ISO as
/// `disc.img`, a sparse `disk.img`) and publishes the finished machine.
///
/// Network and file work stay off the main queue; `phase`, `tile` and
/// `machine` are published on the main queue for the tiles screen.
final class OSTileInstaller: NSObject, ObservableObject, URLSessionDownloadDelegate {
    enum Phase: Equatable {
        case idle
        case downloading(receivedBytes: Int64, expectedBytes: Int64)
        case verifying
        case ready
        case failed(String)

        var isBusy: Bool {
            switch self {
            case .downloading, .verifying: return true
            case .idle, .ready, .failed: return false
            }
        }

        var isDownloading: Bool {
            if case .downloading = self { return true }
            return false
        }
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var tile: OSTile?
    /// The machine made for the last finished tile, ready to start.
    @Published private(set) var machine: VirtualMachine?

    private var session: URLSession?
    private var task: URLSessionDownloadTask?
    private weak var pendingLibrary: VMLibrary?

    /// Extra room kept free beside the ISO, so the sparse disk's first writes
    /// do not fill the phone.
    static let freeSpaceMargin: Int64 = 128 * 1024 * 1024

    deinit {
        task?.cancel()
        session?.invalidateAndCancel()
    }

    // MARK: - Install

    /// Downloads `tile` and turns it into a machine in `library`. One install
    /// runs at a time; call from the main queue.
    func install(
        _ tile: OSTile,
        in library: VMLibrary,
        availableCapacity: (URL) -> Int64? = QEMUSpikeMedia.volumeCapacity
    ) {
        guard !phase.isBusy else { return }
        invalidateSession()
        self.tile = tile
        machine = nil
        pendingLibrary = library
        let needed = tile.isoBytes + OSTileInstaller.freeSpaceMargin
        if let available = availableCapacity(library.storageRoot), available > 0, available < needed {
            phase = .failed(OSTileError.noSpace(needed: needed, available: available).errorDescription ?? "")
            return
        }
        phase = .downloading(receivedBytes: 0, expectedBytes: tile.isoBytes)
        let configuration = URLSessionConfiguration.default
        // Never wait for a network to appear: a tap while offline fails at
        // once with the reason in the tile's card, and the user can retry.
        configuration.waitsForConnectivity = false
        configuration.timeoutIntervalForResource = 60 * 60 * 6
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        self.session = session
        let task = session.downloadTask(with: tile.downloadURL)
        self.task = task
        task.resume()
    }

    /// Stops a download in progress and returns to the idle state. Ignored
    /// while the downloaded ISO is being checked and installed.
    func cancel() {
        guard phase.isDownloading else { return }
        invalidateSession()
        tile = nil
        phase = .idle
    }

    /// Clears a failure so the tiles can be picked again.
    func clearFailure() {
        guard case .failed = phase else { return }
        tile = nil
        phase = .idle
    }

    private func invalidateSession() {
        task?.cancel()
        session?.invalidateAndCancel()
        task = nil
        session = nil
    }

    private func fail(_ error: Error) {
        invalidateSession()
        machine = nil
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        phase = .failed(message)
    }

    // MARK: - URLSessionDownloadDelegate

    func urlSession(
        _ session: URLSession,
        downloadTask: URLSessionDownloadTask,
        didWriteData bytesWritten: Int64,
        totalBytesWritten: Int64,
        totalBytesExpectedToWrite: Int64
    ) {
        let expected = totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : 0
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.task === downloadTask, case .downloading = self.phase else { return }
            self.phase = .downloading(receivedBytes: totalBytesWritten, expectedBytes: expected)
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        if let http = downloadTask.response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.task === downloadTask else { return }
                self.fail(OSTileError.http(http.statusCode))
            }
            return
        }
        // The system deletes `location` when this method returns, so move the
        // file to a private temporary path first.
        let staged = FileManager.default.temporaryDirectory
            .appendingPathComponent("ivm-tile-\(UUID().uuidString).iso")
        do {
            try? FileManager.default.removeItem(at: staged)
            try FileManager.default.moveItem(at: location, to: staged)
        } catch {
            DispatchQueue.main.async { [weak self] in
                guard let self = self, self.task === downloadTask else { return }
                self.fail(OSTileError.io(error.localizedDescription))
            }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.task === downloadTask, let tile = self.tile, let library = self.pendingLibrary else {
                try? FileManager.default.removeItem(at: staged)
                return
            }
            self.beginInstall(staged, tile: tile, library: library)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error = error else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain, nsError.code == NSURLErrorCancelled { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self, self.task === task else { return }
            self.fail(OSTileError.download(error.localizedDescription))
        }
    }

    /// The download is on disk. Create the machine, then check and install the
    /// ISO off the main queue; a failure removes the half-made machine.
    private func beginInstall(_ staged: URL, tile: OSTile, library: VMLibrary) {
        phase = .verifying
        let machine = library.create(name: tile.name, spec: tile.makeSpec())
        self.machine = machine
        DispatchQueue.global(qos: .userInitiated).async { [weak self, weak machine] in
            let result: Result<Void, Error>
            do {
                guard let machine = machine else { throw OSTileError.io("the machine went away") }
                try OSTileInstaller.installDownloadedISO(from: staged, tile: tile, machine: machine)
                result = .success(())
            } catch {
                try? FileManager.default.removeItem(at: staged)
                result = .failure(error)
            }
            DispatchQueue.main.async {
                guard let self = self, self.tile == tile else { return }
                self.invalidateSession()
                switch result {
                case .success:
                    self.phase = .ready
                case .failure(let error):
                    if let machine = machine {
                        library.delete(machine)
                    }
                    self.fail(error)
                }
            }
        }
    }

    // MARK: - The downloaded file

    /// Checks the file against the tile's exact byte count and SHA-256, moves
    /// it to the machine's `disc.img`, and creates the sparse `disk.img`.
    static func installDownloadedISO(from file: URL, tile: OSTile, machine: VirtualMachine) throws {
        try validate(fileAt: file, tile: tile)
        let manager = FileManager.default
        try manager.createDirectory(at: machine.folder, withIntermediateDirectories: true)
        try? manager.removeItem(at: machine.discURL)
        do {
            try manager.moveItem(at: file, to: machine.discURL)
        } catch {
            // The app's temporary folder and Documents share a volume on iOS;
            // a copy keeps this working anywhere else (a test folder).
            try manager.copyItem(at: file, to: machine.discURL)
            try? manager.removeItem(at: file)
        }
        do {
            try QEMUSpikeMedia.makeSparseDisk(at: machine.diskURL, bytes: tile.diskSize.rawValue)
        } catch {
            try? manager.removeItem(at: machine.discURL)
            throw error
        }
    }

    /// Refuses a file whose byte count or SHA-256 is not the one the tile
    /// names. A wrong size is reported first; a same-size file with other
    /// bytes (a truncated or replaced download) fails the hash.
    static func validate(fileAt url: URL, tile: OSTile) throws {
        let size = QEMUSpikeMedia.fileSize(at: url) ?? 0
        guard size == tile.isoBytes else {
            throw OSTileError.sizeMismatch(expected: tile.isoBytes, got: size)
        }
        let digest = try sha256Hex(of: url).lowercased()
        guard digest == tile.sha256.lowercased() else {
            throw OSTileError.checksumMismatch
        }
    }

    /// SHA-256 of a file, read in 1 MB chunks so a 760 MB ISO never sits in
    /// memory at once.
    static func sha256Hex(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while true {
            let chunk = try handle.read(upToCount: 1024 * 1024) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", Int($0)) }.joined()
    }
}
