import Foundation

private let smc = SMCController()

private func log(_ message: String) {
    fputs("zephyr: \(message)\n", stderr)
    fflush(stderr)
}

private func serve() -> Int32 {
    let control = FanControlService(controller: smc)
    let server = HelperServer(path: HelperClient.path, control: control)
    if let error = smc.setAutomatic() { log("Startup recovery: \(error)") }
    let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
    timer.schedule(deadline: .now() + 2, repeating: 2)
    timer.setEventHandler { if let error = control.enforce() { log(error) } }
    timer.resume()
    defer { timer.cancel() }
    return server.run()
}

@main
enum ZephyrHelperMain {
    static func main() {
        if CommandLine.arguments.contains("--dump") {
            let fans = smc.fans()
            print("struct \(zephyr_smc_struct_size())")
            print("fans \(fans.count)")
            for fan in fans {
                let mode = fan.automatic.map { $0 ? "automatic" : "manual" } ?? "unknown"
                print(String(format: "fan %d actual %.0f target %.0f min %.0f max %.0f %@", fan.id, fan.actual ?? -1, fan.target, fan.minimum, fan.maximum, mode))
            }
            let temps = smc.temperatureMap()
            let hottest = temps.values.max() ?? -1
            print(String(format: "temps %d hottest %.1f", temps.count, hottest))
            return
        }
        if geteuid() != 0 {
            fputs("ZephyrHelper must run as root\n", stderr)
            exit(1)
        }
        if CommandLine.arguments.contains("--automatic") {
            if let error = smc.setAutomatic() { log(error); exit(1) }
            exit(0)
        }
        exit(serve())
    }
}
