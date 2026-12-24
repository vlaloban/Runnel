import Foundation

@main struct Checks {
  @MainActor static func main() async throws {
    #if TESTING
      precondition(Vault.service.hasPrefix("org.cloudtunnel.yc.tests."))
      let fake = Data("temporary-test-credential".utf8)
      try Vault.save(fake)
      defer { try? Vault.remove() }
      let model = Model()
      model.hasCredential = true
      model.profile = Profile()
      model.profile?.instance = "example"
      model.profile?.identity = "/test/ssh"
      let original = model.profile?.id
      model.key = "sample"

      model.online = true
      model.busy = true
      model.removeCredential()
      let present = try Vault.read()
      precondition(present == fake)
      model.busy = false
      model.removeCredential()
      let missing = try Vault.read()
      precondition(missing == nil && !model.hasCredential && !model.online)
      precondition(model.key.isEmpty && model.profile?.id == original)
      model.back()
      model.update()
      precondition(!model.editing && !model.busy && model.error.isEmpty)
      model.edit()
      precondition(model.editing && !model.hasCredential)
      try Vault.remove()
      try Vault.save(fake)
      let replaced = try Vault.read()
      precondition(replaced == fake)
      print("Isolated Keychain checks passed")
    #endif
    let demo =
      "ssh-ed25519 "
      + Data(
        [0, 0, 0, 11] + Array("ssh-ed25519".utf8) + [0, 0, 0, 32] + [UInt8](repeating: 1, count: 32)
      ).base64EncodedString()
    let parsed = try serialKey("boot\r\nCLOUDTUNNEL_HOST " + demo + " guest\r\n")
    precondition(parsed == demo)
    precondition((try? hostKey("bad")) == nil)
    precondition(!validID("abc?query=key") && !validID("aaa\n"))
    let body = try requestBody(
      name: "demo", subnet: "subnet", folder: "folder", zone: "region-a", image: "image",
      size: 5_368_709_120, publicKey: demo)
    let data = try JSONSerialization.data(withJSONObject: body)
    let json = String(decoding: data, as: UTF8.self)
    precondition(
      !json.contains("\"address\"") && !json.contains("private_key")
        && json.contains("CLOUDTUNNEL_HOST"))
    let nat = ["oneToOneNat": ["address": "192.0.2.1"]]
    let machine = try Machine(
      [
        "id": "demo", "folderId": "folder", "zoneId": "zone", "name": "example",
        "status": "RUNNING", "networkInterfaces": [["primaryV4Address": nat]],
      ], expected: "demo")
    precondition(machine.ip == "192.0.2.1")
    #if TESTING
      precondition(
        ProbeResult.evaluate(expected: machine.ip, output: machine.ip + "\n", code: 0) == .verified)
      for (response, code) in [
        ("192.0.2.2", Int32(0)), ("invalid", 0), ("", 7), ("", 28), ("", 97),
      ] {
        guard
          case .failed(let reason) = ProbeResult.evaluate(
            expected: machine.ip, output: response, code: code), !reason.isEmpty
        else { fatalError("Expected reason") }
      }
      let sample = Data(
        #"{"ip":"192.0.2.1","city":"Moscow","country":"RU","org":"AS64500 Example Network"}"#.utf8)
      let details = ExitNetwork.decode(sample, expected: machine.ip)
      precondition(
        details?.location == "Russia, Moscow" && details?.asn == "AS64500"
          && details?.operatorName == "Example Network")
      precondition(ExitNetwork.decode(sample, expected: "192.0.2.2") == nil)
      precondition(ExitNetwork.decode(Data("invalid".utf8), expected: machine.ip) == nil)
      let partial = ExitNetwork.decode(
        Data(#"{"ip":"192.0.2.1","country":"RU","org":"Unknown"}"#.utf8), expected: machine.ip)
      precondition(
        partial?.asn == nil && partial?.operatorName == nil && partial?.location == "Russia")
      model.network = details
      model.machine = machine
      model.checking = true
      model.online = true
      model.finishCheck()
      precondition(!model.checking && model.checkResult.contains(machine.ip))
      model.online = false
      precondition(model.network == nil)
      model.finishCheck(problem: "test issue")
      precondition(
        model.checkResult.contains("test issue") && !model.checkResult.contains(machine.ip))
    #endif
    precondition(
      publicIP(["networkInterfaces": [["primaryV4Address": ["oneToOneNat": ["ipVersion": "IPV4"]]]]]
      ) == "")
    var p = Profile()
    p.instance = "example"
    p.identity = "/test/key"
    try p.validate()
    p.port = 0
    do {
      try p.validate()
      fatalError("invalid port")
    } catch {}
    p.port = 5000
    p.user = "root -v"
    do {
      try p.validate()
      fatalError("invalid login")
    } catch {}
    #if TESTING
      p.user = "browserproxy"
      for start in [false, true] {
        var states =
          start ? ["STOPPED", "STARTING", "RUNNING"] : ["RUNNING", "STOPPING", "STOPPED"]
        var commands = 0
        var reads = 0
        try await model.changePower(
          p, start: start,
          send: { url, _, body in
            if body != nil {
              commands += 1
              precondition(url == p.endpoint + (start ? ":start" : ":stop"))
              return ["id": "restricted-operation"]
            }
            precondition(url == p.endpoint)
            reads += 1
            if reads == 2 { throw URLError(.timedOut) }
            return [
              "id": p.instance, "folderId": "folder", "zoneId": "zone", "name": "example",
              "status": states.removeFirst(),
            ]
          }, delay: 0, attempts: 5)
        precondition(states.isEmpty && commands == 1 && !model.awaitingPowerStatus)
        precondition(model.state == (start ? "RUNNING" : "STOPPED"))
      }
      do {
        try await model.changePower(
          p, start: false, send: { _, _, _ in throw Issue("denied") }, delay: 0)
        fatalError("unexpected success")
      } catch { precondition(error.localizedDescription == "denied") }
      do {
        try await model.changePower(
          p, start: false,
          send: { _, _, body in
            if body != nil { return ["id": "op"] }
            return [
              "id": p.instance, "folderId": "folder", "zoneId": "zone", "name": "example",
              "status": "STOPPING",
            ]
          }, delay: 0, attempts: 2)
        fatalError("unexpected success")
      } catch { precondition(model.awaitingPowerStatus && model.state == "STOPPING") }
      print("VM-scoped start, stop, retry, denial and timeout passed")
    #endif
    print("Offline checks passed")
  }
}
