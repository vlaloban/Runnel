import Combine
import SwiftUI

@MainActor final class Model: ObservableObject {
  @Published var profile: Profile?
  @Published var machine: Machine?
  @Published var editing = true
  @Published var error = ""
  @Published var progress = ""
  @Published var busy = false
  @Published var network: ExitNetwork?
  @Published var lookingUpNetwork = false
  @Published var online = false {
    didSet { if !online { network = nil } }
  }
  @Published var checking = false
  @Published var awaitingPowerStatus = false
  @Published var checkResult = ""
  func finishCheck(problem: String? = nil, at date: Date = Date()) {
    checking = false
    let time = date.formatted(date: .omitted, time: .standard)
    if let problem {
      checkResult = time + " · " + problem
    } else if online, let ip = machine?.ip, !ip.isEmpty {
      checkResult = time + " · Exit IP " + ip + " verified"
    } else {
      let reason: String
      if state != "RUNNING" {
        reason = "The server is off."
      } else if machine?.ip.isEmpty != false {
        reason = "The server has no public IPv4 address."
      } else if profile?.pendingPin == true {
        reason = "Waiting for the server host key."
      } else {
        reason = tunnel.failure
      }
      checkResult = time + " · " + reason
    }
  }
  @Published var key = ""
  @Published var updated = ""
  @Published var hasCredential = false
  private var token = ""
  private var expiry = Date.distantPast
  let tunnel = Tunnel()
  var state: String { machine?.state ?? "" }
  var title: String {
    [
      "RUNNING": "Running", "STOPPED": "Stopped", "STARTING": "Starting",
      "STOPPING": "Stopping", "PROVISIONING": "Provisioning", "RESTARTING": "Restarting",
      "": "Unknown",
    ][state] ?? state
  }
  var console: URL {
    guard let m = machine, let p = profile else {
      return URL(string: "https://console.yandex.cloud/")!
    }
    return URL(
      string: "https://console.yandex.cloud/folders/" + m.folder + "/compute/instances/"
        + p.instance + "/overview")!
  }
  func load() {
    do {
      profile = try Profile.load()
      hasCredential = try Vault.read() != nil
      editing = profile == nil || !hasCredential
      if editing { edit() } else { update() }
    } catch { self.error = error.localizedDescription }
  }
  func edit() {
    editing = true
    error = ""
  }
  func back() {
    guard !busy else { return }
    editing = false
    error = ""
    if hasCredential && profile != nil { update() }
  }
  func removeCredential() {
    guard !busy, editing, hasCredential else { return }
    do {
      try Vault.remove()
      tunnel.close()
      online = false
      hasCredential = false
      awaitingPowerStatus = false
      token = ""
      expiry = .distantPast
      checkResult = ""
      machine = nil
      key = ""
      updated = ""

      error = ""
      progress = ""
    } catch { self.error = error.localizedDescription }
  }
  func access(_ d: Data) async throws -> String {
    guard let k = try? JSONDecoder().decode(Key.self, from: d) else {
      throw Issue("Choose an authorized service account JSON key.")
    }
    return try await login(k)
  }
  func activate(_ selected: Profile) {
    tunnel.close()
    profile = selected
    machine = nil
    hasCredential = true
    token = ""
    expiry = .distantPast
    key = ""
    checkResult = ""
    online = false
    editing = false
    update()
  }
  func inspect(_ p: Profile) async throws {
    let previousIP = machine?.ip
    machine = try Machine(try await call(p.endpoint, token), expected: p.instance)
    if ["RUNNING", "STOPPED"].contains(state) { awaitingPowerStatus = false }
    if previousIP != machine?.ip || state != "RUNNING" {
      checkResult = ""
      online = false
    }
    if state != "RUNNING" || machine?.ip.isEmpty == true {
      online = false
      tunnel.close()
    }
  }
  // The key may control one VM without permission to read folder-level operations.
  func changePower(
    _ p: Profile, start: Bool,
    send: (String, String, [String: Any]?) async throws -> [String: Any],
    delay: UInt64 = 3_000_000_000, attempts: Int = 50
  ) async throws {
    let desired = start ? "RUNNING" : "STOPPED"
    let command = start ? "start" : "stop"
    let operation = try await send(p.endpoint + ":" + command, token, [:])
    guard operation["error"] == nil else {
      throw Issue("Yandex Cloud rejected the request. Check VM operations in the console.")
    }
    awaitingPowerStatus = true
    tunnel.close()
    online = false
    checkResult = ""
    machine = nil
    updated = ""
    var misses = 0
    for attempt in 0..<attempts {
      if attempt > 0 { try await Task.sleep(nanoseconds: delay) }
      do {
        let response = try await send(p.endpoint, token, nil)
        machine = try Machine(response, expected: p.instance)
        updated = Date.now.formatted(date: .omitted, time: .standard)
        misses = 0
      } catch {
        if error is CancellationError { throw error }
        misses += 1
        if misses >= 3 {
          machine = nil
          throw Issue(
            "Request accepted but VM status unavailable. " + error.localizedDescription)
        }
        continue
      }
      if state == desired {
        awaitingPowerStatus = false
        return
      }
      if ["ERROR", "CRASHED", "DELETING"].contains(state) {
        throw Issue("VM state · " + state + ". Check operations in the console.")
      }
    }
    throw Issue(
      "Yandex Cloud accepted the request. The status will refresh automatically.")
  }
  func refresh(wait: Bool = false, action: String = "status") async throws {
    guard var p = profile else { return }
    if token.isEmpty || expiry < Date() {
      guard let d = try Vault.read() else { throw Issue("Choose a key in Settings.") }
      token = try await access(d)
      key = String(try JSONDecoder().decode(Key.self, from: d).id.suffix(6))
      expiry = Date().addingTimeInterval(1800)
    }
    try await inspect(p)
    if action == "stop" || action == "start" {
      let start = action == "start"
      guard state == (start ? "STOPPED" : "RUNNING") else {
        throw Issue("VM state changed. Refresh and retry.")
      }
      progress = start ? "Starting server…" : "Stopping server…"
      try await changePower(p, start: start, send: call)
    }
    if state == "RUNNING", let ip = machine?.ip, !ip.isEmpty {
      guard files.isReadableFile(atPath: p.identity) else {
        throw Issue("SSH key missing. Check the local server profile.")
      }
      if p.pendingPin {
        progress = "Waiting for the host key from Yandex Cloud…"
        let out = try await call(p.endpoint + ":serialPortOutput?port=1", token)
        guard let line = try serialKey(out["contents"] as? String ?? "") else { return }
        try p.pin(line)
        p.pendingPin = false
        try p.save()
        profile = p
      }
      progress = "Checking the exit IP over SSH…"
      let wasOnline = online
      online = try await tunnel.connect(ip, profile: p, wait: wait)
      if wasOnline != online { checkResult = "" }
      if online && (!wasOnline || action == "check" || action == "connect") {
        lookingUpNetwork = true
        progress = "Looking up the city and network…"
        let proxy = p.proxy
        network = await Task.detached { ExitNetwork.lookup(ip: ip, proxy: proxy) }.value
        lookingUpNetwork = false
      }
    }
    updated = Date.now.formatted(date: .omitted, time: .standard)
    if action == "open" {
      guard online else { throw Issue("Connect the tunnel and try again.") }
      try p.openChrome()
    }
  }
  func update(_ action: String = "status") {
    guard hasCredential, profile != nil, !busy, !editing else { return }
    let manual = action == "check" || action == "connect"
    checking = manual
    if manual || action == "start" || action == "stop" { checkResult = "" }
    busy = true
    error = ""
    progress = manual ? "Checking server status…" : "Refreshing…"
    Task {
      defer {
        busy = false
        progress = ""
      }
      do {
        try await refresh(wait: action == "start" || action == "connect", action: action)
        if manual { finishCheck() }
      } catch {
        token = ""
        online = false
        checkResult = ""
        if manual {
          finishCheck(problem: error.localizedDescription)
        } else {
          self.error = error.localizedDescription
        }
      }
    }
  }
}
