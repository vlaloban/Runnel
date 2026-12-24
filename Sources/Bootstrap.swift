import Foundation

typealias Object = [String: Any]
let iamBase = "https://iam.api.cloud.yandex.net/iam/v1/"
let resources = "https://resource-manager.api.cloud.yandex.net/resource-manager/v1/"
let subnetsAPI = "https://vpc.api.cloud.yandex.net/vpc/v1/subnets"
typealias Request = (String, String, Object?) async throws -> Object

struct Choice: Identifiable, Equatable {
  let id: String
  let name: String
  let zone: String
  init?(_ obj: Object) {
    guard let id = obj["id"] as? String, validID(id) else { return nil }
    self.id = id
    name = (obj["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? id
    zone = obj["zoneId"] as? String ?? ""
  }
  var label: String { name + (zone.isEmpty ? "" : " · " + zone) }
}
struct Bootstrap {
  var send: Request = call
  func list(_ endpoint: String, _ field: String, _ token: String) async throws -> [Choice] {
    var choices = [Choice]()
    var page = ""
    var visited = Set<String>()
    repeat {
      guard visited.insert(page).inserted, var parts = URLComponents(string: endpoint) else {
        throw Issue("Could not read the resource list.")
      }
      var params = parts.queryItems ?? []
      params.append(URLQueryItem(name: "pageSize", value: "100"))
      if !page.isEmpty { params.append(URLQueryItem(name: "pageToken", value: page)) }
      parts.queryItems = params
      guard let url = parts.url else { throw Issue("Invalid API address.") }
      let response = try await send(url.absoluteString, token, nil)
      for obj in response[field] as? [Object] ?? [] {
        if let status = obj["status"] as? String, status != "ACTIVE" { continue }
        if let choice = Choice(obj) { choices.append(choice) }
      }
      page = response["nextPageToken"] as? String ?? ""
    } while !page.isEmpty
    return choices.sorted { ($0.zone, $0.name) < ($1.zone, $1.name) }
  }
  func wait(_ op: Object, _ token: String) async throws -> Object {
    var result = op
    for _ in 0..<90 {
      try Task.checkCancellation()
      if result["error"] != nil {
        throw Issue("Yandex Cloud operation failed. Check permissions and quotas.")
      }
      if result["done"] as? Bool == true { return result["response"] as? Object ?? [:] }
      guard let id = result["id"] as? String, validID(id) else {
        throw Issue("Missing cloud operation ID.")
      }
      try await Task.sleep(nanoseconds: 1_500_000_000)
      result = try await send("https://operation.api.cloud.yandex.net/operations/" + id, token, nil)
    }
    throw Issue("Operation still pending. Check the Yandex Cloud console.")
  }
  func account(_ folder: String, _ name: String, _ token: String) async throws -> String {
    guard validID(folder), validID(name) else { throw Issue("Invalid folder or account name.") }
    let response = try await wait(
      send(
        iamBase + "serviceAccounts", token,
        ["folderId": folder, "name": name, "description": "Runnel"]), token)
    guard let id = response["id"] as? String, validID(id) else {
      throw Issue("Missing service account ID.")
    }
    return id
  }
  func grant(_ account: String, _ instance: String, _ token: String) async throws {
    guard validID(account), validID(instance) else {
      throw Issue("Select a server before assigning a role.")
    }
    let binding: Object = [
      "roleId": "compute.operator", "subject": ["type": "serviceAccount", "id": account],
    ]
    let delta: Object = ["action": "ADD", "accessBinding": binding]
    _ = try await wait(
      send(
        compute + "instances/" + instance + ":updateAccessBindings", token,
        ["accessBindingDeltas": [delta]]), token)
  }
  func credential(_ account: String, _ token: String) async throws -> Data {
    guard validID(account) else { throw Issue("Invalid service account ID.") }
    let result = try await send(
      iamBase + "keys", token,
      ["serviceAccountId": account, "keyAlgorithm": "RSA_2048", "description": "Runnel"])
    guard let meta = result["key"] as? Object, meta["serviceAccountId"] as? String == account,
      let id = meta["id"] as? String, validID(id), let pem = result["privateKey"] as? String,
      !pem.isEmpty
    else { throw Issue("Yandex Cloud did not return an authorized key.") }
    return try JSONEncoder().encode(Key(id: id, service_account_id: account, private_key: pem))
  }
}
