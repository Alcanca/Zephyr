<p align="center">
  <img src=".github/zephyr-logo.png" width="96" height="96" alt="Zephyr">
</p>

<h1 align="center">Zephyr</h1>

<p align="center">
  Temperatures and fan control in your Mac's menu bar. Free and open source.
</p>

<p align="center">
  <sub>AN ALCANCA PRODUCT</sub>
</p>

<p align="center">
  <a href="https://alcanca.com/zephyr">Download</a> · <a href="https://alcanca.com/zephyr">Website</a> · <a href="LICENSE">MIT License</a>
</p>

---

Zephyr lives in the menu bar. It shows the heat of your CPU, GPU, memory, storage and battery,
lets you hold a fan at the speed you choose, and hands control back to macOS in one click.

- macOS 13 or later, Apple silicon and Intel (one universal app)
- No Dock icon, no account, no tracking, nothing uploaded
- Standard and Advanced views, pinned readings, Celsius or Fahrenheit
- Signed and notarized releases with verified in-app updates

## Install

Download the notarized app from [alcanca.com/zephyr](https://alcanca.com/zephyr), open the DMG and
drag Zephyr to Applications. The first time you set a fan speed, macOS asks for your administrator
password to install Zephyr's small helper, which is the only part that writes to the fans.

## Build from source

You need Xcode 26 or newer (the app uses SwiftUI's macOS 26 APIs and falls back on older systems)
and Python 3 for the socket tests.

```sh
./build.sh                       # builds build/Zephyr.app (universal, app + helper)
./scripts/test.sh --skip-build   # runs the test suite against that build
```

Without a signing identity the build is ad-hoc signed. It reads every temperature, but the
privileged helper only accepts fan commands from Zephyr signed by the publisher's Developer ID
team, so manual fan control and in-app updates only work in the official releases. To sign your
own build set `ZEPHYR_SIGNING_IDENTITY`; to control fans with it, change the team identifier in
`Sources/HelperAuthentication.swift`, `Sources/HelperInstaller.swift` and `Sources/UpdateService.swift`.

The tests link a fake SMC instead of IOKit. They never install the helper or touch real fans.
They cover fan readback and recovery, command ordering, socket timeouts and malformed input,
update validation and rollback.

## How it works

| Part | Files |
| --- | --- |
| Sensor readings and fan writes (SMC, HID) | `SMCController.swift`, `smc.c`, `hid.c`, `ThermalMonitor.swift` |
| Privileged helper and its socket | `HelperMain.swift`, `HelperServer.swift`, `HelperAuthentication.swift`, `SocketIO.swift` |
| Helper installation | `HelperInstaller.swift` |
| Fan commands from the app | `FanCommandClient.swift`, `HelperClient.swift`, `FanControlService.swift` |
| App state and interface | `ZephyrModel.swift`, `ZephyrApp.swift`, `ContentView.swift`, `TemperatureViews.swift` |
| Updates | `UpdateService.swift`, `Base64URL.swift` |

**Temperatures.** Zephyr enumerates the Mac's SMC temperature keys and also reads Apple's HID
temperature sensors when they exist. Each group (CPU, GPU and so on) shows the mean of its sensors.
Invalid, inactive and implausible readings are dropped; nothing is invented when a reading is
missing. M5 Pro and M5 Max, for example, have no known memory sensor, so they show no Memory row: their
`Tm` keys are the performance cores and count as CPU. Advanced shows every sensor with its source key, session minimum and maximum.

**Fans.** The app never writes to the SMC itself. It asks a root helper over a local socket.
The helper accepts manual speeds only from a correctly signed Zephyr, checked by code signature
against the connecting process's audit token, keeps every speed inside the fan's own minimum and
maximum, and returns the fans to automatic when asked or when it restarts. Automatic is always
allowed, so control can always be handed back to macOS.

**Updates.** The app reads a signed manifest from `https://alcanca.com/zephyr/releases/latest.json`.
An update is installed only when its P-256 signature, SHA-256 checksum, version, bundle identifier,
architectures and Developer ID signature all check out. The previous app is kept beside the new
one until the update launches.

Read-only diagnostics, without installing anything or changing the fans:

```sh
build/Zephyr.app/Contents/MacOS/Zephyr --diagnostics > diagnostics.json
```

Sensor names and coverage differ between Mac models and macOS versions. If a reading is missing
or wrong on your Mac, open an issue with that diagnostics file.

## Releases (maintainers)

1. Bump `CFBundleShortVersionString` and `CFBundleVersion` in `Info.plist`.
2. Build with `ZEPHYR_SIGNING_IDENTITY` and notarize with `ZEPHYR_NOTARY_PROFILE` using
   `./scripts/notarize-release.sh` (tests, notarization, stapling, Gatekeeper check).
3. `ZEPHYR_UPDATE_KEY_FILE=<private key> ./scripts/package-release.sh` creates the archive and its
   signed manifest. Nothing is published by these scripts. Keys stay in Keychain or private files,
   never in this repository.

## Contributing

Issues and pull requests are welcome. Please run `./scripts/test.sh` before opening a pull request.
Fan control talks to real hardware: describe which Mac and macOS version you tested on.

## License

[MIT](LICENSE) © Alcanca Group OÜ.
