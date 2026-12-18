import Foundation
import CryptoKit
import Security

struct UpdateManifest: Codable, Sendable {
    var version: String
    var url: String
    var sha256: String
    var build: String? = nil
    var signature: String? = nil
    var updatesMajor: Int? = nil

    var signingMessage: Data {
        Data("zephyr-update-v1\n\(version)\n\(build ?? "")\n\(sha256.lowercased())\n\(url)\n\(updatesMajor ?? 0)".utf8)
    }
    func authenticate(publicKey: String = UpdateService.publicKey) throws {
        guard let build, UpdateService.versionParts(build)?.count == 1,
              let major = UpdateService.versionParts(version)?.first, updatesMajor == major, major == 1,
              let signature, let signatureData = Base64URL.decode(signature),
              let keyData = Base64URL.decode(publicKey), let key = try? P256.Signing.PublicKey(x963Representation: keyData),
              let proof = try? P256.Signing.ECDSASignature(rawRepresentation: signatureData),
              key.isValidSignature(proof, for: signingMessage) else { throw UpdateError.signature }
    }

    func validate() throws {
        guard UpdateService.versionParts(version) != nil,
              sha256.count == 64, sha256.allSatisfy({ $0.isASCII && $0.isHexDigit }),
              let address = URL(string: url), address.scheme == "https",
              address.host == ZephyrEnvironment.host, address.user == nil, address.password == nil,
              address.port == nil, address.query == nil, address.fragment == nil,
              address.path.hasPrefix("/zephyr/releases/"),
              address.path.hasSuffix("/Zephyr.zip"), !address.path.contains("..") else {
            throw UpdateError.invalidManifest
        }
    }
}

enum UpdateError: LocalizedError {
    case invalidManifest, download, checksum, invalidBundle, signature, replacement

    var errorDescription: String? {
        switch self {
        case .invalidManifest: return "The release metadata is incomplete or invalid."
        case .download: return "The update download failed."
        case .checksum: return "The downloaded file does not match the published checksum."
        case .invalidBundle: return "The update is not the expected Zephyr application."
        case .signature: return "The update's code signature could not be verified."
        case .replacement: return "The replacement could not be prepared. Your current app is unchanged."
        }
    }
}

enum UpdateService {
    static let feed = URL(string: ZephyrEnvironment.origin + "/zephyr/releases/latest.json")!
    static let publicKey = "BDM70lKqEsV7uTTKgaMnvd4AAlzFEkry1xXTdDWnF1RdxnzYOX2HOOEEsGXof5zg06vnX4NMSO7GAR0LHJDyfkQ"

    static func check(currentVersion: String) async throws -> UpdateManifest? {
        var request = URLRequest(url: feed)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw UpdateError.download }
        let manifest = try JSONDecoder().decode(UpdateManifest.self, from: data)
        try manifest.validate()
        try manifest.authenticate()
        return isNewer(manifest.version, than: currentVersion) ? manifest : nil
    }

    static func versionParts(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...4).contains(parts.count), parts.allSatisfy({ !$0.isEmpty && $0.count <= 9 && $0.allSatisfy({ $0 >= "0" && $0 <= "9" }) }) else { return nil }
        return parts.compactMap { Int($0) }
    }

    static func isNewer(_ remote: String, than local: String) -> Bool {
        guard let left = versionParts(remote), let right = versionParts(local) else { return false }
        for index in 0..<max(left.count, right.count) {
            let a = index < left.count ? left[index] : 0
            let b = index < right.count ? right[index] : 0
            if a != b { return a > b }
        }
        return false
    }

    static func checksum(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while let data = try handle.read(upToCount: 1_048_576), !data.isEmpty { hash.update(data: data) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func prepare(manifest: UpdateManifest, destination: URL) async throws -> PreparedUpdate {
        try manifest.validate()
        try manifest.authenticate()
        var request = URLRequest(url: URL(string: manifest.url)!)
        request.timeoutInterval = 60
        let (file, response) = try await URLSession.shared.download(for: request)
        defer { try? FileManager.default.removeItem(at: file) }
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw UpdateError.download }
        // Hashing, extraction and signature checks must not block the main actor.
        return try await Task.detached(priority: .utility) {
            try stage(archive: file, manifest: manifest, destination: destination)
        }.value
    }

    static func stage(archive: URL, manifest: UpdateManifest, destination: URL) throws -> PreparedUpdate {
        try manifest.validate()
        try manifest.authenticate()
        guard try checksum(of: archive) == manifest.sha256.lowercased() else { throw UpdateError.checksum }
        let manager = FileManager.default
        let stage = destination.deletingLastPathComponent().appendingPathComponent(".Zephyr-update-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: stage, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        var prepared = false
        defer { if !prepared { try? manager.removeItem(at: stage) } }
        let unpack = stage.appendingPathComponent("unpack", isDirectory: true)
        try manager.createDirectory(at: unpack, withIntermediateDirectories: false)
        try run("/usr/bin/ditto", ["-x", "-k", archive.path, unpack.path])
        let candidate = unpack.appendingPathComponent("Zephyr.app", isDirectory: true)
        try validateBundle(candidate, version: manifest.version, currentApp: destination)
        let candidateInfo = try PropertyListSerialization.propertyList(from: Data(contentsOf: candidate.appendingPathComponent("Contents/Info.plist")), format: nil) as? [String: Any]
        let currentInfo = try PropertyListSerialization.propertyList(from: Data(contentsOf: destination.appendingPathComponent("Contents/Info.plist")), format: nil) as? [String: Any]
        guard candidateInfo?["CFBundleVersion"] as? String == manifest.build,
              let build = manifest.build, let currentBuild = currentInfo?["CFBundleVersion"] as? String,
              isNewer(build, than: currentBuild) else { throw UpdateError.invalidBundle }
        try run("/usr/sbin/spctl", ["--assess", "--type", "execute", candidate.path])
        let result = PreparedUpdate(destination: destination, candidate: candidate, directory: stage)
        try result.writeScript()
        prepared = true
        return result
    }

    static func validateBundle(_ app: URL, version: String, currentApp: URL) throws {
        let manager = FileManager.default
        let info = app.appendingPathComponent("Contents/Info.plist")
        guard let values = try? PropertyListSerialization.propertyList(from: Data(contentsOf: info), format: nil) as? [String: Any],
              values["CFBundleIdentifier"] as? String == ZephyrEnvironment.bundleIdentifier,
              values["CFBundlePackageType"] as? String == "APPL",
              values["CFBundleExecutable"] as? String == "Zephyr",
              values["CFBundleShortVersionString"] as? String == version,
              let minimum = values["LSMinimumSystemVersion"] as? String,
              versionParts(minimum) != nil else { throw UpdateError.invalidBundle }
        let system = ProcessInfo.processInfo.operatingSystemVersion
        guard !isNewer(minimum, than: "\(system.majorVersion).\(system.minorVersion).\(system.patchVersion)") else { throw UpdateError.invalidBundle }
        for path in ["Contents/MacOS/Zephyr", "Contents/MacOS/ZephyrHelper"] {
            let executable = app.appendingPathComponent(path)
            guard manager.isExecutableFile(atPath: executable.path),
                  executable.resolvingSymlinksInPath().path.hasPrefix(app.resolvingSymlinksInPath().path + "/"),
                  try hasRequiredArchitectures(executable) else { throw UpdateError.invalidBundle }
        }
        // Distribution must be Apple Developer ID signed, including upgrades from old ad-hoc builds.
        let team = "ZZ66TJVT3B"
        _ = try signatureInfo(app, identifier: ZephyrEnvironment.bundleIdentifier, team: team)
        _ = try signatureInfo(app.appendingPathComponent("Contents/MacOS/ZephyrHelper"), identifier: ZephyrEnvironment.helperIdentifier, team: team)
    }

    // Do not depend on lipo/Xcode tools being installed on customers' Macs.
    static func hasRequiredArchitectures(_ executable: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: executable)
        defer { try? handle.close() }
        guard let data = try handle.read(upToCount: 4096), data.count >= 8 else { return false }
        func number(_ offset: Int, littleEndian: Bool = false) -> UInt32 {
            let bytes = Array(data[offset..<(offset + 4)])
            let ordered = littleEndian ? bytes.reversed().map { $0 } : bytes
            return ordered.reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
        }
        let magic = number(0)
        let littleEndian = magic == 0xbebafeca || magic == 0xbfbafeca
        let wide = magic == 0xcafebabf || magic == 0xbfbafeca
        guard [UInt32(0xcafebabe), 0xbebafeca, 0xcafebabf, 0xbfbafeca].contains(magic) else { return false }
        let count = Int(number(4, littleEndian: littleEndian))
        let stride = wide ? 32 : 20
        guard (1...64).contains(count), data.count >= 8 + count * stride else { return false }
        let types = Set((0..<count).map { number(8 + $0 * stride, littleEndian: littleEndian) })
        return types.isSuperset(of: [0x0100000c, 0x01000007]) // arm64 and x86_64
    }

    private static func signatureInfo(_ url: URL, identifier: String, team: String?) throws -> [String: Any] {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(url as CFURL, [], &code) == errSecSuccess, let code else { throw UpdateError.signature }
        var requirement: SecRequirement?
        if let team {
            guard team.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { throw UpdateError.signature }
            let text = "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
            guard SecRequirementCreateWithString(text as CFString, [], &requirement) == errSecSuccess else { throw UpdateError.signature }
        }
        let flags = SecCSFlags(rawValue: kSecCSStrictValidate | kSecCSCheckAllArchitectures | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw UpdateError.signature }
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
              let values = information as? [String: Any], values[kSecCodeInfoIdentifier as String] as? String == identifier else { throw UpdateError.signature }
        return values
    }

    static func run(_ executable: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw UpdateError.replacement }
    }
}

struct PreparedUpdate: Sendable {
    let destination: URL
    let candidate: URL
    let directory: URL
    var backup: URL { directory.appendingPathComponent("Previous.app") }
    var script: URL { directory.appendingPathComponent("replace.sh") }

    func writeScript() throws {
        try replacementScript(parentPID: ProcessInfo.processInfo.processIdentifier).write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    }

    // Paths and the launcher are injected only by local tests, never by release metadata.
    func replacementScript(parentPID: Int32, launcher: String = "/usr/bin/open") -> String {
        """
        #!/bin/sh
        set -eu
        destination=\(Self.quote(destination.path))
        candidate=\(Self.quote(candidate.path))
        backup=\(Self.quote(backup.path))
        rollback() {
          status=$?
          trap - EXIT HUP INT TERM
          if [ -d "$backup" ]; then
            if [ -e "$destination" ]; then
              /bin/mv "$destination" \(Self.quote(directory.appendingPathComponent("Failed.app").path)) || exit 1
            fi
            /bin/mv "$backup" "$destination" || exit 1
            \(Self.quote(launcher)) "$destination" || true
          fi
          exit "$status"
        }
        trap rollback EXIT
        trap 'exit 1' HUP INT TERM
        /usr/bin/touch \(Self.quote(directory.appendingPathComponent("ready").path))
        attempts=0
        while kill -0 \(parentPID) 2>/dev/null; do
          attempts=$((attempts + 1))
          [ "$attempts" -lt 300 ] || exit 1
          sleep 0.2
        done
        /bin/mv "$destination" "$backup"
        /bin/mv "$candidate" "$destination"
        \(Self.quote(launcher)) "$destination"
        trap - EXIT HUP INT TERM
        # Retain Previous.app so a launch-time crash can also be recovered manually.
        """
    }

    func launchReplacement() throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/nohup")
        process.arguments = ["/bin/sh", script.path]
        let log = directory.appendingPathComponent("update.log")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let handle = try FileHandle(forWritingTo: log)
        defer { try? handle.close() }
        process.standardOutput = handle
        process.standardError = handle
        try process.run()
        // Do not quit the working app unless the replacement process actually started.
        for _ in 0..<100 {
            if FileManager.default.fileExists(atPath: directory.appendingPathComponent("ready").path) { return }
            guard process.isRunning else { throw UpdateError.replacement }
            Thread.sleep(forTimeInterval: 0.02)
        }
        process.terminate()
        throw UpdateError.replacement
    }

    private static func quote(_ value: String) -> String { "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
