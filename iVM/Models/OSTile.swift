import Foundation

/// One ready-made PC system on the OS tiles screen: a free, bootable ISO that
/// iVM downloads from that project's own HTTPS server, checks byte for byte, and
/// wraps in an x86-64 QEMU machine that starts in one tap.
///
/// Every tile pins the exact file size and SHA-256 of its ISO, at a versioned
/// URL that survives later point releases. A mirror or server that changes
/// the file is refused instead of booted.
struct OSTile: Identifiable, Equatable {
    let id: String
    let name: String
    let tagline: String
    let detail: String
    let symbol: String
    let downloadURL: URL
    /// Exact byte count of the ISO.
    let isoBytes: Int64
    /// Lowercase SHA-256 of the ISO.
    let sha256: String
    let firmware: QEMUFirmware
    let memoryMB: Int
    let diskSize: QEMUSpikeMedia.DiskSize

    /// The host the ISO comes from, shown in the tiles footer.
    var source: String { downloadURL.host ?? "" }

    var sizeText: String { QEMUSpikeMedia.byteText(isoBytes) }

    /// The library machine's spec: an x86-64 Emulate machine that boots the
    /// downloaded ISO under QEMU with the tile's RAM, firmware and disk.
    func makeSpec() -> MachineSpec {
        var spec = MachineSpec()
        spec.mode = .emulate
        spec.architecture = .x86_64
        spec.memoryMB = memoryMB
        spec.firmware = firmware
        spec.bootSource = .disc
        spec.usesDemoFirmware = false
        spec.wantsJIT = false
        spec.remote = nil
        return spec
    }
}

/// The free systems iVM can fetch for the user. Only systems whose own
/// project publishes a direct ISO and allows free copies are listed, and each
/// URL is pinned to a version that stays online. Systems that cannot be pinned
/// — Windows, ReactOS (its ISO ships inside a zip), macOS and the rest — are
/// shown under the other PC systems instead. FreeDOS and KolibriOS publish
/// only compressed archives too, so their ISO is attached in the create flow
/// after the user unpacks it.
enum OSTileCatalog {
    static let tiles: [OSTile] = [
        OSTile(
            id: "alpine",
            name: "Alpine Linux",
            tagline: "A small, security-minded Linux",
            detail: "Free and open source. Boots to a text login: sign in as root with no password. The live system runs from RAM, and setup-alpine can install it to the disk from the CD. Without a network adapter its network step cannot work. BIOS (SeaBIOS) · 1 GB RAM · 2 GB disk.",
            symbol: "terminal",
            downloadURL: URL(string: "https://dl-cdn.alpinelinux.org/alpine/v3.21/releases/x86_64/alpine-standard-3.21.3-x86_64.iso")!,
            isoBytes: 256_901_120,
            sha256: "e5a5b9f57e9c258b69f9e3eecf10a169f7186cb1520c14fc955115099bea2a50",
            firmware: .bios,
            memoryMB: 1024,
            diskSize: .gb2
        ),
        OSTile(
            id: "debian",
            name: "Debian GNU/Linux",
            tagline: "The universal operating system",
            detail: "Free and open source. This is the 13.7.0 netinst ISO from the Debian archive. It starts the text installer, which installs the base system from the CD to the 4 GB disk. Extra packages need a network this machine does not have. BIOS (SeaBIOS) · 2 GB RAM · 4 GB disk.",
            symbol: "shippingbox",
            downloadURL: URL(string: "https://cdimage.debian.org/mirror/cdimage/archive/13.7.0/amd64/iso-cd/debian-13.7.0-amd64-netinst.iso")!,
            isoBytes: 792_723_456,
            sha256: "a7ef94ac2fb9a7fec454552abd629b7cc9d5155c886165a45649f5ce6167e355",
            firmware: .bios,
            memoryMB: 2048,
            diskSize: .gb4
        ),
        OSTile(
            id: "openbsd",
            name: "OpenBSD",
            tagline: "A secure BSD Unix",
            detail: "Free and open source. This is the 8.0 amd64 install ISO. It boots to the OpenBSD installer, which asks its questions on the console screen; the key bar helps with Enter and the arrow keys. No network adapter, so it installs only from the ISO. BIOS (SeaBIOS) · 1 GB RAM · 2 GB disk.",
            symbol: "fish",
            downloadURL: URL(string: "https://cdn.openbsd.org/pub/OpenBSD/8.0/amd64/install80.iso")!,
            isoBytes: 832_565_248,
            sha256: "bc85d747c6ee4354d14fbfeee38087500386a2e9d86fa7b5ab13d840d902aa33",
            firmware: .bios,
            memoryMB: 1024,
            diskSize: .gb2
        ),
    ]
}

/// A PC system on the OS tiles screen that iVM cannot download itself.
///
/// Either the user brings an ISO they downloaded from the vendor — Windows,
/// whose download links expire, and ReactOS, which ships its ISO inside a zip
/// — or the system cannot run on iVM's x86-64 QEMU machine at all: macOS has
/// no ISO and an Apple-hardware licence, ChromeOS Flex is a USB image for
/// certified PCs, OpenHarmony publishes development-board images, and Horizon
/// OS is Meta's headset system. Each card states which, and links to the
/// vendor's own page.
struct OSOtherSystem: Identifiable, Equatable {
    enum Availability: Equatable {
        /// iVM cannot download the ISO, but the create flow can build a
        /// machine once the user attaches one, with this firmware preselected
        /// (UEFI for Windows, BIOS for the 32-bit x86 ReactOS disc).
        case bringYourOwnISO(firmware: QEMUFirmware)
        /// The system cannot boot on iVM's x86-64 machine.
        case unavailable

        /// Short status shown at the top right of the card.
        var badge: String {
            switch self {
            case .bringYourOwnISO: return "Your ISO"
            case .unavailable: return "Not available"
            }
        }
    }

    let id: String
    let name: String
    let tagline: String
    let detail: String
    let symbol: String
    /// The vendor's own page for the system or its download.
    let infoURL: URL
    let infoLabel: String
    let availability: Availability

    /// The firmware the create flow preselects for a bring-your-own-ISO card;
    /// nil for cards that cannot run.
    var createFirmware: QEMUFirmware? {
        if case .bringYourOwnISO(let firmware) = availability { return firmware }
        return nil
    }

    /// True when the card offers the button that opens the create flow.
    var opensCreateFlow: Bool { createFirmware != nil }
}

/// The other PC systems shown under the free tiles. None of them is a
/// download: the list exists so the tiles screen says plainly what iVM can and
/// cannot do with Windows, ReactOS, macOS, ChromeOS, OpenHarmony and
/// Horizon OS.
enum OSOtherSystemCatalog {
    static let systems: [OSOtherSystem] = [
        OSOtherSystem(
            id: "windows",
            name: "Windows",
            tagline: "Microsoft's PC operating system",
            detail: "Microsoft gives Windows 10 and 11 ISOs free from its download page, but the links expire, so iVM cannot pin one. Download an ISO on a computer, move it to this device and tap Open create flow below: x86-64 is preselected and discs up to \(DiscImportError.maximumText) are accepted. Windows 11 setup checks TPM 2.0, Secure Boot and 64 GB of disk, which this machine lacks. The largest disk is 4 GB, far below what Windows needs to install, so setup cannot finish an install. There is no network adapter and QEMU runs on TCI, so it is slow.",
            symbol: "desktopcomputer",
            infoURL: URL(string: "https://www.microsoft.com/software-download/windows11")!,
            infoLabel: "Microsoft download page",
            availability: .bringYourOwnISO(firmware: .uefi)
        ),
        OSOtherSystem(
            id: "reactos",
            name: "ReactOS",
            tagline: "A free, open-source rebuild of Windows",
            detail: "Free and open source. ReactOS 0.4.16 comes as a zip with one 32-bit x86 (i386) ISO inside, so iVM cannot pin a direct ISO link. Unpack the zip on a computer, move the ISO to this device and tap Open create flow below: x86-64 and BIOS (SeaBIOS) are preselected and discs up to \(DiscImportError.maximumText) are accepted. The ISO is a combined live and setup disc with a BIOS boot loader: its menu starts a live desktop or the installer. ReactOS is still alpha software. There is no network adapter and QEMU runs on TCI, so it is slow.",
            symbol: "arrow.triangle.2.circlepath",
            infoURL: URL(string: "https://reactos.org/download/")!,
            infoLabel: "ReactOS download page",
            availability: .bringYourOwnISO(firmware: .bios)
        ),
        OSOtherSystem(
            id: "macos",
            name: "macOS",
            tagline: "Apple's desktop operating system",
            detail: "Apple ships macOS as an installer app, not an ISO, and its licence allows macOS only on Apple hardware. iVM's x86-64 machine cannot run it.",
            symbol: "laptopcomputer",
            infoURL: URL(string: "https://www.apple.com/macos/")!,
            infoLabel: "Apple macOS page",
            availability: .unavailable
        ),
        OSOtherSystem(
            id: "chromeos",
            name: "ChromeOS",
            tagline: "Google's cloud-first operating system",
            detail: "Google gives ChromeOS only on Chromebooks. ChromeOS Flex is a USB installer for certified PCs, not an ISO, and Google does not support it in virtual machines.",
            symbol: "globe",
            infoURL: URL(string: "https://chromeos.google/products/chromeos-flex/")!,
            infoLabel: "ChromeOS Flex page",
            availability: .unavailable
        ),
        OSOtherSystem(
            id: "openharmony",
            name: "OpenHarmony",
            tagline: "The open-source base of HarmonyOS",
            detail: "OpenHarmony publishes development-board and emulator images for its own toolchain, not a generic x86-64 PC ISO for QEMU.",
            symbol: "hexagon",
            infoURL: URL(string: "https://www.openharmony.cn/")!,
            infoLabel: "OpenHarmony site",
            availability: .unavailable
        ),
        OSOtherSystem(
            id: "horizon",
            name: "Horizon OS",
            tagline: "Meta's headset operating system",
            detail: "Horizon OS runs on Meta Quest headsets. Meta ships no PC installer, and the system is built for headset hardware, not an x86-64 PC.",
            symbol: "eyeglasses",
            infoURL: URL(string: "https://www.meta.com/quest/")!,
            infoLabel: "Meta Quest page",
            availability: .unavailable
        ),
    ]
}
