import AppKit

enum HelperInstaller {
    static func install() -> String? {
        guard let helper = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("ZephyrHelper") else {
            return "Zephyr could not find its helper."
        }
        // Stop an existing manual mode before replacing its privileged controller.
        _ = HelperClient.send("AUTO", timeout: 5)
        let script = installationScript(helper: helper, identifier: UUID().uuidString)
        // Execute the approved script from signed app memory. Never run a mutable user-owned script as root.
        let escaped = script.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
        let source = "do shell script \"\(escaped)\" with administrator privileges with prompt \"Zephyr needs administrator approval to control the fans.\""
        var error: NSDictionary?
        guard let appleScript = NSAppleScript(source: source) else { return "Could not ask for approval." }
        _ = appleScript.executeAndReturnError(&error)
        if error != nil { return "Administrator approval is required to change fan speed." }
        return HelperClient.ping() ? nil : "Fan control did not start."
    }

    static func installationScript(helper: URL, identifier: String) -> String {
        let directory = "/Library/PrivilegedHelperTools/.zephyr-install-" + identifier
        let requirement = "-R=anchor apple generic and identifier \"\(ZephyrEnvironment.helperIdentifier)\" and certificate leaf[subject.OU] = \"ZZ66TJVT3B\""
        return """
        set -eu
        stage=\(shellQuote(directory))
        target=/Library/PrivilegedHelperTools/\(ZephyrEnvironment.helperIdentifier)
        plist=/Library/LaunchDaemons/\(ZephyrEnvironment.helperIdentifier).plist
        /usr/bin/install -d -m 755 /Library/PrivilegedHelperTools
        /bin/mkdir -m 700 "$stage"
        changed=0
        success=0
        cleanup() {
          status=$?
          trap - EXIT
          if [ "$changed" = 1 ] && [ "$success" = 0 ]; then
            /bin/launchctl bootout system/\(ZephyrEnvironment.helperIdentifier) >/dev/null 2>&1 || true
            if [ -f "$stage/PreviousHelper" ]; then /bin/mv -f "$stage/PreviousHelper" "$target"; else /bin/rm -f "$target"; fi
            if [ -f "$stage/Previous.plist" ]; then
              /bin/mv -f "$stage/Previous.plist" "$plist"
              /bin/launchctl bootstrap system "$plist" || true
            else /bin/rm -f "$plist"; fi
          fi
          /bin/rm -rf "$stage"
          exit "$status"
        }
        trap cleanup EXIT
        /usr/bin/install -m 755 \(shellQuote(helper.path)) "$stage/NewHelper"
        /usr/sbin/chown root:wheel "$stage/NewHelper"
        /usr/bin/codesign --verify --strict \(shellQuote(requirement)) "$stage/NewHelper"
        /bin/cat > "$stage/New.plist" <<'ZEPHYR_PLIST'
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
        <key>Label</key><string>\(ZephyrEnvironment.helperIdentifier)</string>
        <key>ProgramArguments</key><array><string>/Library/PrivilegedHelperTools/\(ZephyrEnvironment.helperIdentifier)</string></array>
        <key>RunAtLoad</key><true/>
        <key>KeepAlive</key><true/>
        <key>StandardErrorPath</key><string>/var/log/zephyr-helper.log</string>
        <key>StandardOutPath</key><string>/var/log/zephyr-helper.log</string>
        </dict></plist>
        ZEPHYR_PLIST
        /bin/chmod 644 "$stage/New.plist"
        /usr/sbin/chown root:wheel "$stage/New.plist"
        /usr/bin/plutil -lint "$stage/New.plist" >/dev/null
        if [ -f "$target" ]; then /bin/cp -p "$target" "$stage/PreviousHelper"; fi
        if [ -f "$plist" ]; then /bin/cp -p "$plist" "$stage/Previous.plist"; fi
        changed=1
        /bin/launchctl bootout system/\(ZephyrEnvironment.helperIdentifier) >/dev/null 2>&1 || true
        /bin/mv -f "$stage/NewHelper" "$target"
        /bin/mv -f "$stage/New.plist" "$plist"
        /bin/rm -f \(ZephyrEnvironment.socket)
        /bin/launchctl bootstrap system "$plist"
        for attempt in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
          if [ -S \(ZephyrEnvironment.socket) ]; then success=1; exit 0; fi
          /bin/sleep 0.2
        done
        exit 1
        """
    }
    private static func shellQuote(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
