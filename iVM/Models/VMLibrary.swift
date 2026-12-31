import Combine
import Foundation

/// The machine library, backed by `Documents/iVM`.
///
/// Layout:
///
///     Documents/iVM/library.json
///     Documents/iVM/<uuid>/boot.bin
///
/// Keeping each machine in its own folder means a future engine can drop a
/// disk image, UEFI variables or saved state beside the config without any
/// migration.
final class VMLibrary: ObservableObject {
    @Published private(set) var machines: [VirtualMachine] = []
    @Published private(set) var error: String?

    private let root: URL
    private let manifest: URL

    init() {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        root = documents.appendingPathComponent("iVM", isDirectory: true)
        manifest = root.appendingPathComponent("library.json")
        prepareRoot()
        load()
    }

    // MARK: - Loading and saving

    private func prepareRoot() {
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    private func load() {
        guard let data = try? Data(contentsOf: manifest) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let records = try? decoder.decode([MachineRecord].self, from: data) else {
            error = "The library file could not be read. It was left untouched."
            return
        }
        machines = records.map { record in
            VirtualMachine(
                id: record.id,
                name: record.name,
                createdAt: record.createdAt,
                spec: record.spec,
                folder: folder(for: record.id)
            )
        }
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            let data = try encoder.encode(machines.map(\.record))
            try data.write(to: manifest, options: .atomic)
            error = nil
        } catch {
            self.error = "Could not save the library: \(error.localizedDescription)"
        }
    }

    // MARK: - Mutations

    @discardableResult
    func create(name: String, spec: MachineSpec) -> VirtualMachine {
        let id = UUID()
        let url = folder(for: id)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let machine = VirtualMachine(
            id: id,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Machine" : name,
            createdAt: Date(),
            spec: spec,
            folder: url
        )
        machines.insert(machine, at: 0)
        save()
        return machine
    }

    func rename(_ machine: VirtualMachine, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        machine.name = trimmed.isEmpty ? machine.name : trimmed
        save()
    }

    func delete(_ machine: VirtualMachine) {
        machine.session.stop()
        machines.removeAll { $0.id == machine.id }
        try? FileManager.default.removeItem(at: machine.folder)
        // The password is a credential for another computer; deleting the
        // machine must delete it too.
        RemoteCredentialStore.removePassword(for: machine.id)
        save()
    }

    /// Copies a user-supplied boot image into the machine's folder, flattening
    /// an ELF first and refusing one that cannot fit the machine's RAM.
    ///
    /// Called from the create flow, where the file is still outside the app
    /// sandbox, so the security scope has to be opened around the copy.
    func installBootImage(from url: URL, for machine: VirtualMachine) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let data = try Data(contentsOf: url)
        // A flat .bin passes through; an ELF32 RISC-V executable is flattened
        // here, so the engine always boots bytes at 0x8000_0000.
        let image = try BootImage.flatImage(from: data)
        guard !image.isEmpty else { throw BootImageError.empty }
        try BootImage.validateFit(imageBytes: image.count, ramBytes: machine.spec.memoryBytes)
        try Data(image).write(to: machine.bootImageURL, options: .atomic)
    }

    /// Copies a disc image into the machine's folder.
    ///
    /// ISO files are large, so this moves bytes with the file system instead of
    /// reading them into memory. The cap is a phone-storage decision, not a
    /// format one. `availableCapacity` is injectable so a test can prove the
    /// refusal without filling a phone.
    func installDisc(
        from url: URL,
        for machine: VirtualMachine,
        availableCapacity: (URL) -> Int64? = QEMUSpikeMedia.volumeCapacity
    ) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else { throw DiscImportError.empty }
        guard size <= DiscImportError.maximumBytes else { throw DiscImportError.tooLarge }
        // An ISO this large must not be copied into a phone that cannot hold
        // it: refuse before the copy instead of failing half-way through it.
        if let available = availableCapacity(machine.folder), available > 0, Int64(size) > available {
            throw QEMUSpikeMedia.MediaError.noSpace(needed: Int64(size), available: available)
        }

        try? FileManager.default.removeItem(at: machine.discURL)

        // The picker hands over a copy in tmp and Files hands over one in
        // Inbox. Moving that copy costs one write instead of two — which
        // matters when the disc is gigabytes — and it also cleans up a file
        // nothing else will read. A URL from outside the container (the
        // simulator, a debug harness) still has to be copied.
        if DiscImport.isDisposableSource(url),
           (try? FileManager.default.moveItem(at: url, to: machine.discURL)) != nil {
            return
        }
        try FileManager.default.copyItem(at: url, to: machine.discURL)
    }

    func removeDisc(for machine: VirtualMachine) {
        try? FileManager.default.removeItem(at: machine.discURL)
        // No caller removes a disc on its own yet; keep the path in one place
        // so a future "detach disc" action is a one-liner.
    }

    /// Creates the sparse writable disk an x86-64 machine installs onto. The
    /// file gets its full logical size without writing data, so phone space is
    /// used only as the guest writes. An existing non-empty disk is never
    /// replaced: recreating it would erase what the guest saved.
    @discardableResult
    func installDisk(for machine: VirtualMachine, bytes: Int64) throws -> Bool {
        if (QEMUSpikeMedia.fileSize(at: machine.diskURL) ?? 0) > 0 { return false }
        try QEMUSpikeMedia.makeSparseDisk(at: machine.diskURL, bytes: bytes)
        return true
    }

    func folder(for id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    /// The iVM folder, exposed so machines can be inspected over the Files app
    /// (the app declares `UIFileSharingEnabled`).
    var storageRoot: URL { root }
}

enum DiscImportError: LocalizedError {
    /// The ISO import limit. It is a phone-storage choice, not a format one:
    /// 8 GB lets a Windows 10 or 11 x86-64 ISO (about 5–6 GB) attach in the
    /// create flow, and a copy that does not fit the phone still fails with
    /// the file system's own out-of-space error.
    static let maximumBytes = 8 * 1024 * 1024 * 1024

    /// The cap in whole GB, so every message and screen that names it reads
    /// from the same constant.
    static var maximumText: String { "\(maximumBytes / (1024 * 1024 * 1024)) GB" }

    case empty
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .empty: return "That disc image is empty."
        case .tooLarge: return "That disc image is larger than \(DiscImportError.maximumText)."
        }
    }
}
