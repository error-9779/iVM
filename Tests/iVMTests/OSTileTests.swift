import CryptoKit
import XCTest

@testable import iVM

/// The OS tiles: the pinned catalog, the x86-64 machine each tile makes, and
/// the size/SHA-256 checks that run before a downloaded ISO becomes a machine.
final class OSTileTests: XCTestCase {

    // MARK: - Catalog

    func testCatalogTilesAreCompleteAndPinned() {
        let tiles = OSTileCatalog.tiles
        XCTAssertGreaterThanOrEqual(tiles.count, 3)
        XCTAssertEqual(Set(tiles.map(\.id)).count, tiles.count, "tile ids must be unique")
        XCTAssertEqual(Set(tiles.map(\.name)).count, tiles.count, "tile names must be unique")
        for tile in tiles {
            XCTAssertEqual(tile.downloadURL.scheme, "https", "\(tile.name) must use HTTPS")
            XCTAssertEqual(tile.downloadURL.host?.isEmpty, false, "\(tile.name) needs a host")
            XCTAssertTrue(tile.downloadURL.lastPathComponent.lowercased().hasSuffix(".iso"), tile.downloadURL.absoluteString)
            XCTAssertGreaterThan(tile.isoBytes, 0, "\(tile.name) needs a pinned byte count")
            XCTAssertLessThanOrEqual(tile.isoBytes, Int64(DiscImportError.maximumBytes), "\(tile.name) must fit the import cap")
            XCTAssertEqual(tile.sha256.count, 64, "\(tile.name) needs a SHA-256")
            XCTAssertTrue(tile.sha256.allSatisfy { $0.isHexDigit && !$0.isUppercase }, "\(tile.name) SHA-256 must be lowercase hex")
            XCTAssertTrue(MachineSpec.memoryRange(for: .x86_64).contains(tile.memoryMB), "\(tile.name) RAM is out of range")
            XCTAssertEqual(tile.memoryMB % MachineSpec.memoryStep(for: .x86_64), 0, "\(tile.name) RAM must be a 512 MB step")
            XCTAssertGreaterThan(tile.diskSize.rawValue, 0)
            XCTAssertFalse(tile.tagline.isEmpty)
            XCTAssertFalse(tile.detail.isEmpty)
            XCTAssertEqual(tile.source, tile.downloadURL.host, "the source line names the ISO host")
            XCTAssertFalse(tile.source.isEmpty)
            XCTAssertFalse(tile.symbol.isEmpty)
        }
        XCTAssertEqual(Set(tiles.map(\.id)), ["alpine", "debian", "openbsd"])
    }

    /// Each tile is pinned to a versioned URL, an exact byte count and a
    /// SHA-256. Changing one without the others is how a tile would download
    /// the wrong file, so the tests spell all three out for every tile.
    func testTilesKeepTheirPinnedFiles() throws {
        let expected: [String: (url: String, bytes: Int64, sha: String, memoryMB: Int, disk: QEMUSpikeMedia.DiskSize)] = [
            "alpine": (
                "https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/x86_64/alpine-standard-3.21.3-x86_64.iso",
                256_901_120,
                "e5a5b9f57e9c258b69f9e3eecf10a169f7186cb1520c14fc955115099bea2a50",
                1024,
                QEMUSpikeMedia.DiskSize.gb2
            ),
            "debian": (
                "https://cdimage.debian.org/mirror/cdimage/archive/13.7.0/amd64/iso-cd/debian-13.7.0-amd64-netinst.iso",
                792_723_456,
                "a7ef94ac2fb9a7fec454552abd629b7cc9d5155c886165a45649f5ce6167e355",
                2048,
                QEMUSpikeMedia.DiskSize.gb4
            ),
            "openbsd": (
                "https://cdn.openbsd.org/pub/OpenBSD/8.0/amd64/install80.iso",
                832_565_248,
                "bc85d747c6ee4354d14fbfeee38087500386a2e9d86fa7b5ab13d840d902aa33",
                1024,
                QEMUSpikeMedia.DiskSize.gb2
            ),
        ]
        XCTAssertEqual(Set(OSTileCatalog.tiles.map(\.id)), Set(expected.keys))
        for tile in OSTileCatalog.tiles {
            let pin = try XCTUnwrap(expected[tile.id])
            XCTAssertEqual(tile.downloadURL.absoluteString, pin.url, tile.id)
            XCTAssertEqual(tile.isoBytes, pin.bytes, tile.id)
            XCTAssertEqual(tile.sha256, pin.sha, tile.id)
            XCTAssertEqual(tile.firmware, .bios, tile.id)
            XCTAssertEqual(tile.memoryMB, pin.memoryMB, tile.id)
            XCTAssertEqual(tile.diskSize, pin.disk, tile.id)
        }
    }

    /// The other PC systems sit under the free tiles. Windows and ReactOS are
    /// the cards iVM can build a machine for once the user supplies an ISO;
    /// the rest are listed as unavailable, each with a reason and an HTTPS
    /// vendor link. Pinning the ids, availability and firmware keeps a card
    /// from silently turning into a download or losing its reason.
    func testOtherSystemsAreListedWithHonestStatus() {
        let systems = OSOtherSystemCatalog.systems
        XCTAssertEqual(systems.map(\.id), ["windows", "reactos", "macos", "chromeos", "openharmony", "horizon"])
        XCTAssertEqual(Set(systems.map(\.name)).count, systems.count, "system names must be unique")
        for system in systems {
            XCTAssertEqual(system.infoURL.scheme, "https", "\(system.name) must link to HTTPS")
            XCTAssertEqual(system.infoURL.host?.isEmpty, false, "\(system.name) needs a vendor host")
            XCTAssertFalse(system.tagline.isEmpty, system.name)
            XCTAssertFalse(system.detail.isEmpty, system.name)
            XCTAssertFalse(system.infoLabel.isEmpty, system.name)
            XCTAssertFalse(system.symbol.isEmpty, system.name)
            if case .bringYourOwnISO = system.availability {
                XCTAssertNotNil(system.createFirmware, "\(system.name) must name its firmware")
            } else {
                XCTAssertNil(system.createFirmware, "\(system.name) cannot run and needs no firmware")
            }
        }
        let expected: [String: OSOtherSystem.Availability] = [
            "windows": .bringYourOwnISO(firmware: .uefi),
            "reactos": .bringYourOwnISO(firmware: .bios),
            "macos": .unavailable,
            "chromeos": .unavailable,
            "openharmony": .unavailable,
            "horizon": .unavailable,
        ]
        XCTAssertEqual(Dictionary(uniqueKeysWithValues: systems.map { ($0.id, $0.availability) }), expected)
        XCTAssertEqual(OSOtherSystem.Availability.bringYourOwnISO(firmware: .uefi).badge, "Your ISO")
        XCTAssertEqual(OSOtherSystem.Availability.unavailable.badge, "Not available")
        let windows = systems.first { $0.id == "windows" }
        XCTAssertEqual(windows?.opensCreateFlow, true, "Windows is the card that opens the create flow")
        XCTAssertTrue(windows?.detail.contains("8 GB") == true, "the Windows card names the disc import cap")
        XCTAssertEqual(windows?.createFirmware, .uefi, "Windows 10/11 boots under UEFI")

        let reactos = systems.first { $0.id == "reactos" }
        XCTAssertEqual(reactos?.opensCreateFlow, true, "ReactOS is a bring-your-own-ISO card")
        XCTAssertEqual(reactos?.infoURL.absoluteString, "https://reactos.org/download/")
        XCTAssertEqual(reactos?.createFirmware, .bios, "the 32-bit x86 ReactOS ISO boots under BIOS")
        XCTAssertTrue(reactos?.detail.contains("BIOS (SeaBIOS)") == true, "the ReactOS card names the preselected firmware")
        XCTAssertTrue(reactos?.detail.contains("8 GB") == true, "the ReactOS card names the disc import cap")
        XCTAssertTrue(reactos?.detail.contains("zip") == true, "the ReactOS card says the ISO comes inside a zip")
        XCTAssertTrue(reactos?.detail.contains("alpha") == true, "the ReactOS card says the system is still alpha software")
        XCTAssertEqual(
            systems.filter(\.opensCreateFlow).map(\.id),
            ["windows", "reactos"],
            "only the bring-your-own-ISO cards open the create flow"
        )
    }

    /// The import cap must be large enough for a modern Windows x86-64 ISO
    /// (about 5–6 GB), which is what the Windows card sends to the create flow.
    func testDiscImportCapFitsAWindowsISO() {
        XCTAssertGreaterThanOrEqual(DiscImportError.maximumBytes, 6 * 1024 * 1024 * 1024)
        XCTAssertEqual(DiscImportError.maximumText, "8 GB")
        XCTAssertTrue(DiscImportError.tooLarge.errorDescription?.contains(DiscImportError.maximumText) == true)
    }

    func testATileMakesAnX86QEMUSpec() {
        for tile in OSTileCatalog.tiles {
            let spec = tile.makeSpec()
            XCTAssertEqual(spec.mode, .emulate, tile.name)
            XCTAssertEqual(spec.architecture, .x86_64, tile.name)
            XCTAssertEqual(spec.memoryMB, tile.memoryMB, tile.name)
            XCTAssertEqual(spec.firmware, tile.firmware, tile.name)
            XCTAssertEqual(spec.bootSource, .disc, tile.name)
            XCTAssertFalse(spec.usesDemoFirmware, tile.name)
            XCTAssertFalse(spec.wantsJIT, tile.name)
            XCTAssertNil(spec.remote, tile.name)
        }
    }

    // MARK: - Download checks

    func testValidateAcceptsAFileWithThePinnedSizeAndHash() throws {
        let data = Data("not really an ISO, but bytes to hash".utf8)
        let tile = testTile(data: data)
        let url = temporaryFile(data)
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertNoThrow(try OSTileInstaller.validate(fileAt: url, tile: tile))
        XCTAssertEqual(try OSTileInstaller.sha256Hex(of: url), tile.sha256)
    }

    func testValidateRefusesAWrongSize() throws {
        let tile = testTile(data: Data("0123456789".utf8))
        let url = temporaryFile(Data("01234".utf8))
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try OSTileInstaller.validate(fileAt: url, tile: tile)) { error in
            XCTAssertEqual(error as? OSTileError, OSTileError.sizeMismatch(expected: 10, got: 5))
        }
    }

    func testValidateRefusesDifferentBytesOfTheSameSize() throws {
        let tile = testTile(data: Data("abcdefghij".utf8))
        let url = temporaryFile(Data("0123456789".utf8))
        defer { try? FileManager.default.removeItem(at: url) }

        XCTAssertThrowsError(try OSTileInstaller.validate(fileAt: url, tile: tile)) { error in
            XCTAssertEqual(error as? OSTileError, OSTileError.checksumMismatch)
        }
    }

    // MARK: - Installing

    func testInstallMovesTheISOIntoTheMachineAndMakesTheDisk() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = Data(repeating: 0x5A, count: 4096)
        let tile = testTile(data: data)
        let downloaded = folder.appendingPathComponent("download.iso")
        try data.write(to: downloaded)
        let machine = makeMachine(tile: tile, folder: folder)

        try OSTileInstaller.installDownloadedISO(from: downloaded, tile: tile, machine: machine)

        XCTAssertFalse(FileManager.default.fileExists(atPath: downloaded.path), "the download moved into the machine")
        XCTAssertEqual(try Data(contentsOf: machine.discURL), data)
        XCTAssertTrue(machine.hasDisc)
        XCTAssertTrue(machine.hasDisk)
        let attributes = try FileManager.default.attributesOfItem(atPath: machine.diskURL.path)
        XCTAssertEqual((attributes[.size] as? NSNumber)?.int64Value, tile.diskSize.rawValue)
        let launch = try XCTUnwrap(machine.makeQEMULaunch())
        XCTAssertEqual(launch.iso, machine.discURL)
        XCTAssertEqual(launch.disk, machine.diskURL)
        XCTAssertEqual(launch.firmware, .bios)
        XCTAssertEqual(launch.memoryMB, 512)
        XCTAssertNil(launch.uefiVars)
        XCTAssertEqual(launch.name, "iVM: \(tile.name)")
    }

    func testInstallRefusesABadFileAndMakesNoDisc() throws {
        let folder = temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let tile = testTile(data: Data(repeating: 0x01, count: 64))
        let downloaded = folder.appendingPathComponent("bad.iso")
        try Data(repeating: 0x02, count: 64).write(to: downloaded)
        let machine = makeMachine(tile: tile, folder: folder)

        XCTAssertThrowsError(try OSTileInstaller.installDownloadedISO(from: downloaded, tile: tile, machine: machine)) { error in
            XCTAssertEqual(error as? OSTileError, OSTileError.checksumMismatch)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: machine.discURL.path))
        XCTAssertFalse(machine.hasDisk)
        XCTAssertTrue(FileManager.default.fileExists(atPath: downloaded.path), "the helper does not delete a refused file")
    }

    func testInstallRefusesATileWhenThePhoneIsFull() {
        let library = VMLibrary()
        let before = library.machines.count
        let installer = OSTileInstaller()
        let tile = testTile(data: Data(repeating: 0x01, count: 64))

        installer.install(tile, in: library, availableCapacity: { _ in 1 })

        XCTAssertEqual(library.machines.count, before, "a refused tile makes no machine")
        XCTAssertNil(installer.machine)
        guard case .failed(let message) = installer.phase else {
            XCTFail("expected a no-space failure, got \(installer.phase)")
            return
        }
        XCTAssertTrue(message.contains("free"), message)
        XCTAssertFalse(installer.phase.isBusy)
    }

    // MARK: - Errors

    func testErrorsNameTheProblem() {
        XCTAssertTrue(OSTileError.noSpace(needed: 500, available: 100).errorDescription?.contains("free") == true)
        XCTAssertTrue(OSTileError.sizeMismatch(expected: 10, got: 5).errorDescription?.contains("5") == true)
        XCTAssertTrue(OSTileError.checksumMismatch.errorDescription?.contains("SHA-256") == true)
        XCTAssertTrue(OSTileError.http(404).errorDescription?.contains("404") == true)
        XCTAssertNotNil(OSTileError.download("offline").errorDescription)
        XCTAssertNotNil(OSTileError.io("disk full").errorDescription)
    }

    // MARK: - Helpers

    private func testTile(data: Data) -> OSTile {
        OSTile(
            id: "test",
            name: "Test OS",
            tagline: "A test tile",
            detail: "A test tile",
            symbol: "pc",
            downloadURL: URL(string: "https://example.com/test.iso")!,
            isoBytes: Int64(data.count),
            sha256: sha256Hex(data),
            firmware: .bios,
            memoryMB: 512,
            diskSize: .mb512
        )
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", Int($0)) }.joined()
    }

    private func makeMachine(tile: OSTile, folder: URL) -> VirtualMachine {
        let machineFolder = folder.appendingPathComponent("machine", isDirectory: true)
        try? FileManager.default.createDirectory(at: machineFolder, withIntermediateDirectories: true)
        return VirtualMachine(
            id: UUID(),
            name: tile.name,
            createdAt: Date(),
            spec: tile.makeSpec(),
            folder: machineFolder
        )
    }

    private func temporaryFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("ivm-tile-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func temporaryFile(_ data: Data) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("ivm-tile-test-\(UUID().uuidString).iso")
        try? data.write(to: url)
        return url
    }
}
