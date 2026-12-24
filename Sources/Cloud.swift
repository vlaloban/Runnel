import Foundation
import Security

struct Issue: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}
struct Key: Codable {
  let id: String, service_account_id: String, private_key: String
}
enum Vault {
  #if TESTING
    static let service = "org.cloudtunnel.yc.tests." + UUID().uuidString
  #else
    static let service = "org.cloudtunnel.yc.credentials"
  #endif
  static let query: [String: Any] = [
    kSecClass as String: kSecClassGenericPassword,
    kSecAttrService as String: service,
    kSecAttrAccount as String: "service-account",
  ]
  static func read() throws -> Data? {
    var q = query
    q[kSecReturnData as String] = true
    var item: CFTypeRef?
    let code = SecItemCopyMatching(q as CFDictionary, &item)
    if code == errSecItemNotFound { return nil }
    guard code == errSecSuccess, let d = item as? Data else {
      throw Issue("Cannot access Keychain (\(code)).")
    }
    return d
  }
  static func remove() throws {
    let code = SecItemDelete(query as CFDictionary)
    guard code == errSecSuccess || code == errSecItemNotFound else {
      throw Issue("Could not remove the key from Keychain (\(code)).")
    }
  }
  static func save(_ data: Data) throws {
    var q = query
    q[kSecValueData as String] = data
    q[kSecAttrLabel as String] = "Runnel · Yandex Cloud"
    var code = SecItemAdd(q as CFDictionary, nil)
    if code == errSecDuplicateItem {
      code = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    }
    guard code == errSecSuccess, try read() == data else {
      throw Issue("Could not verify the saved key (\(code)).")
    }
  }
}
extension Data {
  var url64: String {
    base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(
      of: "/", with: "_"
    ).replacingOccurrences(of: "=", with: "")
  }
}
let compute = "https://compute.api.cloud.yandex.net/compute/v1/"
let iam = "https://iam.api.cloud.yandex.net/iam/v1/tokens"
func jwt(_ k: Key) throws -> String {
  let fields = k.private_key.components(separatedBy: "-----BEGIN PRIVATE KEY-----")
  guard fields.count == 2,
    let encoded = fields.last?.components(separatedBy: "-----END PRIVATE KEY-----").first,
    let der = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters)
  else { throw Issue("Select an authorized Yandex Cloud JSON key.") }
  let attrs =
    [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPrivate] as CFDictionary
  let convert = Process()
  let input = Pipe()
  let output = Pipe()
  convert.executableURL = URL(fileURLWithPath: "/usr/bin/openssl")
  convert.arguments = ["rsa", "-inform", "DER", "-outform", "DER", "-passin", "pass:"]
  convert.standardInput = input
  convert.standardOutput = output
  convert.standardError = FileHandle.nullDevice
  try convert.run()
  input.fileHandleForWriting.write(der)
  input.fileHandleForWriting.closeFile()
  let rsa = output.fileHandleForReading.readDataToEndOfFile()
  convert.waitUntilExit()
  guard convert.terminationStatus == 0, let key = SecKeyCreateWithData(rsa as CFData, attrs, nil)
  else { throw Issue("macOS could not read the RSA private key.") }
  let now = Int(Date().timeIntervalSince1970)
  let header = try JSONSerialization.data(withJSONObject: [
    "alg": "PS256", "typ": "JWT", "kid": k.id,
  ])
  let claims = try JSONSerialization.data(
    withJSONObject: ["iss": k.service_account_id, "aud": iam, "iat": now, "exp": now + 300]
      as [String: Any])
  let msg = header.url64 + "." + claims.url64
  guard
    let sig = SecKeyCreateSignature(
      key, .rsaSignatureMessagePSSSHA256, Data(msg.utf8) as CFData, nil)
  else { throw Issue("Could not sign the request.") }
  return msg + "." + (sig as Data).url64
}
func call(_ url: String, _ token: String = "", body: [String: Any]? = nil) async throws -> [String:
  Any]
{
  var r = URLRequest(
    url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
  if !token.isEmpty { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
  if let b = body {
    r.httpMethod = "POST"
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    r.httpBody = try JSONSerialization.data(withJSONObject: b)
  }
  let session = URLSession(configuration: .ephemeral)
  defer { session.finishTasksAndInvalidate() }
  let (d, res) = try await session.data(for: r)
  let code = (res as? HTTPURLResponse)?.statusCode ?? 0
  guard (200...299).contains(code),
    let obj = try JSONSerialization.jsonObject(with: d) as? [String: Any]
  else {
    if code == 403 && url.hasPrefix(compute + "instances/") {
      let action =
        url.hasSuffix(":stop")
        ? "stopping the VM"
        : url.hasSuffix(":start")
          ? "starting the VM"
          : url.contains(":serialPortOutput")
            ? "reading the serial console"
            : url.hasSuffix(":updateAccessBindings") ? "assigning a VM role" : "reading VM details"
      throw Issue("Yandex Cloud denied access to the following action · " + action + " (403).")
    }
    throw Issue(
      code == 403
        ? "Insufficient permissions. Check folder, VM and service account access."
        : "Yandex Cloud error (\(code)). Check the key and network connection.")
  }
  return obj
}
func login(_ k: Key) async throws -> String {
  guard let token = try await call(iam, body: ["jwt": try jwt(k)])["iamToken"] as? String else {
    throw Issue("Yandex Cloud rejected the key.")
  }
  return token
}
