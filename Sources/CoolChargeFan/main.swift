import CoolChargeCore
import Foundation

// The privileged helper. It runs as root and can do one thing: set the fan speed, within the
// limits of the fan. It accepts requests only from the user who installed it.
//
//   CoolChargeFan <uid> [socket path]

nonisolated(unsafe) var mustStop: sig_atomic_t = 0

func serve() -> Int32 {
    let arguments = CommandLine.arguments
    guard arguments.count >= 2, let owner = uid_t(arguments[1]) else { return 64 }
    let path = arguments.count > 2 ? arguments[2] : FanProtocol.socketPath
    guard let fans = Fans() else { return 0 }

    signal(SIGTERM) { _ in mustStop = 1 }
    signal(SIGINT) { _ in mustStop = 1 }
    // An earlier copy could have stopped without cleaning up.
    var isWorking = fans.apply(level: nil)
    defer { _ = fans.apply(level: nil) }

    let listener = socket(AF_UNIX, SOCK_STREAM, 0)
    unlink(path)
    guard listener >= 0,
          FanSocket.withAddress(path, { bind(listener, $0, $1) }) == 0,
          chmod(path, 0o666) == 0,  // Every request is checked against `owner` below.
          listen(listener, 4) == 0
    else { return 1 }
    defer { close(listener); unlink(path) }

    var requested: Int?
    var applied: Int?
    var lastRequest = ContinuousClock.now

    while mustStop == 0 {
        // Sleep without a request; watch the chip temperature while the fans are under control.
        var waiting = pollfd(fd: listener, events: Int16(POLLIN), revents: 0)
        let ready = poll(&waiting, 1, requested == nil ? 60_000 : 2_000)

        var client: Int32 = -1
        if ready > 0 {
            client = accept(listener, nil, nil)
            var user = uid_t.max
            var group = gid_t.max
            if client >= 0 {
                FanSocket.setTimeout(client)
                if getpeereid(client, &user, &group) == 0, user == owner || user == 0,
                   let line = FanSocket.readLine(client), let request = FanProtocol.parse(line) {
                    requested = request
                    lastRequest = .now
                } else {
                    close(client)
                    client = -1
                }
            }
        }

        // This clock also counts sleep, so an old request never survives a night.
        if requested != nil, ContinuousClock.now - lastRequest > .seconds(FanGuard.lease) { requested = nil }
        let level = FanGuard.level(requested: requested, chipTemperature: requested == nil ? nil : fans.chipTemperature)
        if level != nil || applied != nil || client >= 0 {
            // Repeat the write: macOS can take the control back.
            isWorking = fans.apply(level: level)
            if !isWorking { _ = fans.apply(level: nil) }
            applied = isWorking ? level : nil
        }
        if client >= 0 {
            let reply = FanStatus(level: applied, isWorking: isWorking && (requested == nil || applied != nil)).line
            _ = write(client, reply, reply.utf8.count)
            close(client)
        }
    }
    return 0
}

exit(serve())
