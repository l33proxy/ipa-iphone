import Darwin
import Foundation
import IDevice
import RouteCore

enum LinkError: LocalizedError {
    case failure(String)
    var errorDescription: String? {
        switch self { case .failure(let message): return message }
    }
}

enum PairingRecord {
    private static let maxBytes = 512 * 1024

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PrivatePairing", isDirectory: true)
    }
    static var file: URL { folder.appendingPathComponent("remote.plist") }
    static var exists: Bool { FileManager.default.fileExists(atPath: file.path) }

    static func read() throws -> Data {
        guard exists else { throw LinkError.failure("Import this iPhone’s RemotePairing file first.") }
        return try Data(contentsOf: file)
    }

    static func handle(for data: Data) throws -> OpaquePointer {
        guard !data.isEmpty, data.count <= maxBytes else { throw invalid }
        var pairing: OpaquePointer?
        let error = data.withUnsafeBytes { bytes in
            rp_pairing_file_from_bytes(bytes.bindMemory(to: UInt8.self).baseAddress, UInt(bytes.count), &pairing)
        }
        if let error { idevice_error_free(error); throw invalid }
        guard let pairing else { throw invalid }
        return pairing
    }

    static func store(from url: URL) throws {
        let scope = url.startAccessingSecurityScopedResource()
        defer { if scope { url.stopAccessingSecurityScopedResource() } }
        let stream = try FileHandle(forReadingFrom: url)
        defer { try? stream.close() }
        let data = try stream.read(upToCount: maxBytes + 1) ?? Data()
        let pairing = try handle(for: data)
        rp_pairing_file_free(pairing)
        var directory = folder
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                               attributes: [.protectionKey: FileProtectionType.complete])
        var options = URLResourceValues()
        options.isExcludedFromBackup = true
        try directory.setResourceValues(options)
        try data.write(to: file, options: [.atomic, .completeFileProtection])
    }

    static func remove() throws {
        if exists { try FileManager.default.removeItem(at: file) }
    }

    private static let invalid = LinkError.failure("Invalid RemotePairing record. Export a fresh record using idevice_pair.")
}

private final class CompletionGate: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = true
    var isPending: Bool { lock.withLock { pending } }
    func claim() -> Bool {
        lock.withLock {
            let wasPending = pending
            pending = false
            return wasPending
        }
    }
}

protocol DeviceLocationLink: AnyObject {
    func prepare(port: UInt16) async throws -> String
    func set(_ point: Point) async throws
    func clear() async throws
    func mount(folder: URL, port: UInt16, cryptex: Bool) async throws -> String
    func release()
}

final class DeveloperLink: DeviceLocationLink, @unchecked Sendable {
    private static let endpoint = "10.7.0.1"
    private let queue = DispatchQueue(label: "org.routepilot.location-link", qos: .utility)
    private var adapter: OpaquePointer?
    private var handshake: OpaquePointer?
    private var server: OpaquePointer?
    private var channel: OpaquePointer?

    deinit { closeHandles() }

    func prepare(port: UInt16) async throws -> String {
        let data = try PairingRecord.read()
        return try await run(step: "Developer connection", timeout: 22) {
            self.closeHandles()
            do {
                try self.openTunnel(data: data, port: port)
                let image = self.imageStatus()
                guard let adapter = self.adapter, let handshake = self.handshake else {
                    throw LinkError.failure("The local tunnel returned no session.")
                }
                try Self.check(remote_server_connect_rsd(adapter, handshake, &self.server), step: "DVT service. Image: \(image).")
                guard let server = self.server else { throw LinkError.failure("DVT returned no service.") }
                try Self.check(location_simulation_new(server, &self.channel), step: "Location service")
                guard self.channel != nil else { throw LinkError.failure("DVT returned no location channel.") }
                return image == "Unknown" ? "DVT available" : image
            } catch {
                self.closeHandles()
                throw error
            }
        }
    }

    func set(_ point: Point) async throws {
        try await run(step: "Set test location", timeout: 10) {
            guard let channel = self.channel else { throw LinkError.failure("Connect the developer service first.") }
            try Self.check(location_simulation_set(channel, point.lat, point.lon), step: "Set test location")
        }
    }

    func mount(folder: URL, port: UInt16, cryptex: Bool) async throws -> String {
        let data = try PairingRecord.read()
        return try await run(step: "Developer image mount", timeout: 180) {
            let access = folder.startAccessingSecurityScopedResource()
            defer { if access { folder.stopAccessingSecurityScopedResource() } }
            self.closeHandles()
            defer { self.closeHandles() }
            try self.openTunnel(data: data, port: port)
            guard let adapter = self.adapter, let handshake = self.handshake else {
                throw LinkError.failure("No developer tunnel was opened.")
            }
            let current = self.imageStatus()
            if current == "Mounted image reported" || current == "Cryptex mounted" { return current }
            if cryptex {
                var assets: OpaquePointer?
                try Self.check(cryptex1_assets_load(folder.path, &assets), step: "Read Apple Cryptex1 assets")
                guard let assets else { throw LinkError.failure("Choose the extracted Apple Cryptex1 DDI folder.") }
                defer { cryptex1_assets_free(assets) }
                try Self.check(cryptexd_install_ddi(adapter, handshake, assets, nil), step: "Install Apple DDI cryptex")
                return "Cryptex mount completed"
            }
            try self.mountPersonalized(folder: folder, adapter: adapter, handshake: handshake)
            return "Image mount completed"
        }
    }

    func clear() async throws {
        try await run(step: "Restore GPS", timeout: 10) {
            defer { self.closeHandles() }
            guard let channel = self.channel else { throw LinkError.failure("No open location channel. Reconnect and retry.") }
            try Self.check(location_simulation_clear(channel), step: "Restore GPS")
        }
    }

    func release() { queue.async { self.closeHandles() } }

    private func openTunnel(data: Data, port: UInt16) throws {
        let pairing = try PairingRecord.handle(for: data)
        defer { rp_pairing_file_free(pairing) }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        guard Self.endpoint.withCString({ inet_pton(AF_INET, $0, &address.sin_addr) }) == 1 else {
            throw LinkError.failure("Invalid loopback address.")
        }
        let error = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { socket in
                tunnel_create_rppairing(socket, socklen_t(MemoryLayout<sockaddr_in>.size), "RoutePilot",
                                        pairing, nil, nil, &adapter, &handshake)
            }
        }
        try Self.check(error, step: "Local pairing tunnel")
    }

    private func imageStatus() -> String {
        guard let adapter, let handshake else { return "Unknown" }
        if ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 27 {
            var installed: UnsafeMutablePointer<InstalledCryptexC>?
            if let error = cryptexd_installed_ddi(adapter, handshake, &installed) {
                idevice_error_free(error)
            } else if let installed {
                cryptexd_free_installed_cryptex(installed)
                return "Cryptex mounted"
            }
        }
        var mounter: OpaquePointer?
        if let error = image_mounter_connect_rsd(adapter, handshake, &mounter) {
            idevice_error_free(error)
            return "Unknown"
        }
        guard let mounter else { return "Unknown" }
        defer { image_mounter_free(mounter) }
        var devices: UnsafeMutablePointer<plist_t?>?
        var count = 0
        if let error = image_mounter_copy_devices(mounter, &devices, &count) {
            idevice_error_free(error)
            return "Unknown"
        }
        if let devices { idevice_plist_array_free(devices, UInt(count)) }
        return count > 0 ? "Mounted image reported" : "No image reported"
    }

    private func mountPersonalized(folder: URL, adapter: OpaquePointer, handshake: OpaquePointer) throws {
        func read(_ name: String) throws -> Data {
            let url = folder.appendingPathComponent(name)
            do {
                let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, size <= 150 * 1024 * 1024 else { throw RouteError.data }
                return try Data(contentsOf: url, options: .mappedIfSafe)
            } catch {
                throw LinkError.failure("Could not read \(name) from the selected developer-image folder.")
            }
        }
        let image = try read("Image.dmg")
        let cache = try read("Image.dmg.trustcache")
        let manifest = try read("BuildManifest.plist")
        var lockdown: OpaquePointer?
        try Self.check(lockdownd_connect_rsd(adapter, handshake, &lockdown), step: "Developer Lockdown")
        guard let lockdown else { throw LinkError.failure("Lockdown returned no connection.") }
        defer { lockdownd_client_free(lockdown) }
        var value: plist_t?
        try Self.check(lockdownd_get_value(lockdown, "UniqueChipID", nil, &value), step: "Read personalization identifier")
        guard let value else { throw LinkError.failure("Apple personalization identifier is unavailable.") }
        defer { plist_free(value) }
        var chip: UInt64 = 0
        plist_get_uint_val(value, &chip)
        guard chip != 0 else { throw LinkError.failure("Apple personalization identifier is invalid.") }
        var mounter: OpaquePointer?
        try Self.check(image_mounter_connect_rsd(adapter, handshake, &mounter), step: "Image mounter")
        guard let mounter else { throw LinkError.failure("Apple image mounter returned no client.") }
        defer { image_mounter_free(mounter) }
        let result = image.withUnsafeBytes { imageBytes in
            cache.withUnsafeBytes { cacheBytes in
                manifest.withUnsafeBytes { manifestBytes in
                    image_mounter_mount_personalized_rsd(
                        mounter, adapter, handshake,
                        imageBytes.bindMemory(to: UInt8.self).baseAddress, image.count,
                        cacheBytes.bindMemory(to: UInt8.self).baseAddress, cache.count,
                        manifestBytes.bindMemory(to: UInt8.self).baseAddress, manifest.count,
                        nil, chip)
                }
            }
        }
        try Self.check(result, step: "Mount personalized Apple image")
    }

    private func closeHandles() {
        if let channel { location_simulation_free(channel) }
        if let server { remote_server_free(server) }
        if let handshake { rsd_handshake_free(handshake) }
        if let adapter { adapter_free(adapter) }
        channel = nil
        server = nil
        handshake = nil
        adapter = nil
    }

    private static func check(_ error: UnsafeMutablePointer<IdeviceFfiError>?, step: String) throws {
        guard let error else { return }
        let code = error.pointee.code
        idevice_error_free(error)
        throw LinkError.failure("\(step) failed (idevice \(code)).")
    }

    private func run<T: Sendable>(step: String, timeout: Double, _ operation: @escaping @Sendable () throws -> T) async throws -> T {
        try await withCheckedThrowingContinuation { continuation in
            let gate = CompletionGate()
            let timer = DispatchSource.makeTimerSource(queue: .global(qos: .utility))
            timer.schedule(deadline: .now() + timeout)
            timer.setEventHandler {
                timer.cancel()
                if gate.claim() { continuation.resume(throwing: LinkError.failure("\(step) timed out.")) }
            }
            timer.resume()
            queue.async {
                guard gate.isPending else { return }
                let result = Result(catching: operation)
                if gate.claim() {
                    timer.cancel()
                    continuation.resume(with: result)
                } else {
                    // A late set can arrive after the UI deadline. Clear via the same tunnel.
                    if let channel = self.channel, let error = location_simulation_clear(channel) {
                        idevice_error_free(error)
                    }
                    self.closeHandles()
                }
            }
        }
    }
}
