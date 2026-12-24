import Foundation

func publicIP(_ obj: [String: Any]) -> String {
  guard
    let n = (obj["networkInterfaces"] as? [[String: Any]])?.first(where: {
      ($0["primaryV4Address"] as? [String: Any])?["oneToOneNat"] != nil
    }),
    let v = n["primaryV4Address"] as? [String: Any],
    let nat = v["oneToOneNat"] as? [String: Any],
    let ip = nat["address"] as? String, inet_pton4(ip)
  else { return "" }
  return ip
}
func inet_pton4(_ s: String) -> Bool {
  var a = in_addr()
  return inet_pton(AF_INET, s, &a) == 1
}
enum ProbeResult: Equatable {
  case verified
  case failed(String)
  static func evaluate(expected: String, output: String, code: Int32) -> Self {
    switch code {
    case 0:
      let actual = output.trimmingCharacters(in: .whitespacesAndNewlines)
      guard inet_pton4(actual) else { return .failed("The IP check returned no IPv4 address.") }
      return actual == expected
        ? .verified
        : .failed("Exit IP " + actual + " does not match server IP " + expected + ".")
    case 7: return .failed("Cannot connect to the local SOCKS proxy.")
    case 28: return .failed("The IP service did not respond within 6 seconds.")
    case 97: return .failed("The SOCKS proxy could not reach the IP service.")
    default: return .failed("Tunnel IP check failed (curl error \(code)).")
    }
  }
}
func probe(_ ip: String, _ proxy: String) -> ProbeResult {
  let p = Process()
  let pipe = Pipe()
  p.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
  p.arguments = [
    "-q", "-fsS", "--max-time", "6", "--noproxy", "", "--socks5-hostname", proxy,
    "https://api.ipify.org",
  ]
  p.standardOutput = pipe
  p.standardError = FileHandle.nullDevice
  do { try p.run() } catch { return .failed("Could not start curl.") }
  let d = pipe.fileHandleForReading.readDataToEndOfFile()
  p.waitUntilExit()
  return .evaluate(
    expected: ip, output: String(decoding: d, as: UTF8.self), code: p.terminationStatus)
}
@MainActor final class Tunnel {
  private(set) var failure = ""
  private var child: Process?
  private var server = ""
  func close() {
    if let p = child, p.isRunning { p.terminate() }
    child = nil
    server = ""
  }
  func connect(_ ip: String, profile: Profile, wait: Bool) async throws -> Bool {
    failure = "SSH connection failed. Check server access and the SSH key."
    let proxy = profile.proxy
    guard inet_pton4(ip) else {
      close()
      return false
    }
    if ip != server { close() }
    for _ in 0..<(wait ? 25 : 1) {
      if child?.isRunning != true {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ssh")
        p.currentDirectoryURL = profile.directory
        p.arguments = [
          "-F", "/dev/null", "-o", "ForwardAgent=no", "-o", "UpdateHostKeys=no", "-N", "-T", "-D",
          proxy, "-o", "ExitOnForwardFailure=yes", "-o", "BatchMode=yes", "-o",
          "HostKeyAlias=cloud-tunnel", "-o", "UserKnownHostsFile=known_hosts", "-o",
          "GlobalKnownHostsFile=/dev/null", "-o", "StrictHostKeyChecking=yes", "-o",
          "IdentitiesOnly=yes", "-o", "IdentityAgent=none", "-o", "ConnectTimeout=6", "-o",
          "ServerAliveInterval=10", "-o", "ServerAliveCountMax=2", "-i", profile.identity, "-l",
          profile.user, "--", ip,
        ]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try p.run()
        child = p
        server = ip
        try await Task.sleep(nanoseconds: 1_200_000_000)
      }
      if child?.isRunning == true {
        let success = await Task.detached { probe(ip, proxy) }.value
        if child?.isRunning == true {
          switch success {
          case .verified:
            failure = ""
            return true
          case .failed(let reason): failure = reason
          }
        }
      }
      if wait { try await Task.sleep(nanoseconds: 2_000_000_000) }
    }
    return false
  }
}

struct ExitNetwork: Equatable, Sendable {
  let ip: String
  let location: String
  let operatorName: String?
  let asn: String?

  private struct Response: Decodable {
    let ip: String
    let country, city, org: String?
  }

  static func decode(_ data: Data, expected: String) -> Self? {
    guard let response = try? JSONDecoder().decode(Response.self, from: data),
      response.ip == expected, inet_pton4(expected)
    else { return nil }
    let code = response.country?.uppercased()
    let country = code.flatMap {
      Locale(identifier: "en_US").localizedString(forRegionCode: $0) ?? $0
    }
    let city = response.city
    let location = [country, city].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    let parts = (response.org ?? "").split(maxSplits: 1, whereSeparator: { $0.isWhitespace })
    let asn = parts.first.map(String.init).flatMap { matches($0, "AS[0-9]{1,10}") ? $0 : nil }
    let name = asn != nil && parts.count == 2 ? String(parts[1]) : nil
    guard !location.isEmpty || asn != nil else { return nil }
    return ExitNetwork(ip: expected, location: location, operatorName: name, asn: asn)
  }

  static func lookup(ip: String, proxy: String) -> Self? {
    let process = Process()
    let output = Pipe()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/curl")
    process.arguments = [
      "-q", "-fsS", "--max-time", "5", "--max-filesize", "65536", "--noproxy", "",
      "--socks5-hostname", proxy, "https://ipinfo.io/json",
    ]
    process.standardOutput = output
    process.standardError = FileHandle.nullDevice
    do { try process.run() } catch { return nil }
    let data = output.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { return nil }
    return decode(data, expected: ip)
  }
}
