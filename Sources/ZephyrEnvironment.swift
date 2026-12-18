import Foundation

enum ZephyrEnvironment {
    #if ZEPHYR_SANDBOX
    static let name = "sandbox"
    static let host = "staging.alcanca.com"
    static let bundleIdentifier = "com.alcanca.zephyr.sandbox"
    static let socket = "/var/run/zephyr-sandbox.sock"
    #else
    static let name = "live"
    static let host = "alcanca.com"
    static let bundleIdentifier = "com.alcanca.zephyr"
    static let socket = "/var/run/zephyr.sock"
    #endif
    #if ZEPHYR_TESTING
    // Regression/visual fixtures must never edit either installed app's preferences.
    static let defaults = UserDefaults(suiteName: "com.alcanca.zephyr.testing." + UUID().uuidString)!
    #elseif ZEPHYR_SANDBOX
    static let defaults = UserDefaults(suiteName: "com.alcanca.zephyr.sandbox.preferences")!
    #else
    static let defaults = UserDefaults.standard
    #endif
    static let origin = "https://" + host
    static let helperIdentifier = bundleIdentifier + ".helper"
}
