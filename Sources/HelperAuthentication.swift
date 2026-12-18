import Foundation
import Security

enum HelperAuthentication {
    /// Manual fan commands are accepted only from Zephyr signed by this team.
    static let clientRequirement = "anchor apple generic and identifier \"\(ZephyrEnvironment.bundleIdentifier)\" and certificate leaf[subject.OU] = \"ZZ66TJVT3B\""

    static func trustedPeer(_ descriptor: Int32) -> Bool {
        // The audit token identifies this exact process image; a PID can be reused or exec'd into.
        var token = audit_token_t()
        var length = socklen_t(MemoryLayout<audit_token_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &length) == 0,
              length == socklen_t(MemoryLayout<audit_token_t>.size) else { return false }
        let tokenData = withUnsafeBytes(of: &token) { Data($0) }
        var code: SecCode?
        let attributes = [kSecGuestAttributeAudit as String: tokenData] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess, let code else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString(clientRequirement as CFString, [], &requirement) == errSecSuccess else { return false }
        return SecCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess
    }
}
