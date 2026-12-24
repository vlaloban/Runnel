import AppKit
import Foundation

let files = FileManager.default
// Keep existing profiles in place. They contain absolute paths to SSH keys.
private let base = files.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
private let legacy = base.appendingPathComponent("CloudTunnel")
let support = files.fileExists(atPath: legacy.appendingPathComponent("profile.json").path)
  ? legacy : base.appendingPathComponent("Runnel")
let settings = support.appendingPathComponent("profile.json")
func matches(_ string: String, _ pattern: String) -> Bool {
  string.range(of: "^(?:" + pattern + ")\\z", options: .regularExpression) != nil
}
func validID(_ id: String) -> Bool { matches(id, "[a-z][a-z0-9-]{2,62}") }
func privateFolder(_ url: URL) throws {
  try files.createDirectory(
    at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
  try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: url.path)
}
func writePrivate(_ data: Data, to url: URL) throws {
  try data.write(to: url, options: .atomic)
  try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
}
struct Profile: Codable {
  var id = UUID()
  var instance = ""
  var user = "browserproxy"
  var port = Int.random(in: 20000...48000)
  var identity = ""
  var browserData: String?
  var pendingPin = false
  var directory: URL { support.appendingPathComponent(id.uuidString) }
  var hosts: URL { directory.appendingPathComponent("known_hosts") }
  var proxy: String { "127.0.0.1:\(port)" }
  var browser: String { browserData ?? directory.appendingPathComponent("Chrome").path }
  var endpoint: String { compute + "instances/" + instance }
  func validate() throws {
    guard validID(instance), matches(user, "[a-z_][a-z0-9_-]{0,31}"), (1024...65535).contains(port),
      identity.hasPrefix("/")
    else { throw Issue("Check the VM ID, SSH user, key path and port.") }
  }
  func save() throws {
    try validate()
    try privateFolder(directory)
    try writePrivate(try JSONEncoder().encode(self), to: settings)
  }
  static func load() throws -> Self? {
    guard files.fileExists(atPath: settings.path) else { return nil }
    let p = try JSONDecoder().decode(Self.self, from: Data(contentsOf: settings))
    try p.validate()
    return p
  }
  func pin(_ key: String) throws {
    let line = try hostKey(key)
    try privateFolder(directory)
    try writePrivate(Data("cloud-tunnel \(line)\n".utf8), to: hosts)
  }
  func openChrome() throws {
    guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"),
      let exe = Bundle(url: app)?.executableURL
    else { throw Issue("Install Google Chrome and try again.") }
    let p = Process()
    p.executableURL = exe
    p.arguments = [
      "--user-data-dir=" + browser, "--proxy-server=socks5://" + proxy,
      "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1", "--disable-quic",
      "--force-webrtc-ip-handling-policy=disable_non_proxied_udp", "--no-first-run",
      "--no-default-browser-check", "--new-window", "https://api.ipify.org",
    ]
    try p.run()
  }
}
func hostKey(_ input: String) throws -> String {
  let parts = input.split(whereSeparator: { $0.isWhitespace })
  guard let idx = parts.firstIndex(of: "ssh-ed25519"), parts.indices.contains(idx + 1),
    let key = Data(base64Encoded: String(parts[idx + 1])), key.count == 51,
    key.prefix(19) == Data([0, 0, 0, 11] + Array("ssh-ed25519".utf8) + [0, 0, 0, 32])
  else { throw Issue("An ssh-ed25519 host public key is required.") }
  return "ssh-ed25519 " + key.base64EncodedString()
}
func serialKey(_ log: String) throws -> String? {
  guard
    let line = log.components(separatedBy: .newlines).last(where: {
      $0.hasPrefix("CLOUDTUNNEL_HOST ")
    })
  else { return nil }
  return try hostKey(line)
}
struct Machine {
  let state: String, name: String, folder: String, zone: String, ip: String
  init(_ obj: [String: Any], expected: String) throws {
    guard obj["id"] as? String == expected, let s = obj["status"] as? String,
      let n = obj["name"] as? String, let f = obj["folderId"] as? String, validID(f),
      let z = obj["zoneId"] as? String
    else { throw Issue("Yandex Cloud did not return the selected VM.") }
    state = s
    name = n
    folder = f
    zone = z
    ip = publicIP(obj)
  }
}
