import Foundation

@main struct WizardChecks {
  static func main() async throws {
    var urls = [String]()
    let api = Bootstrap { url, token, body in
      precondition(token == "test")
      urls.append(url)
      if url.contains("clouds?") {
        if url.contains("pageToken=") { return ["clouds": [["id": "second", "name": "Beta"]]] }
        return [
          "clouds": [["id": "first", "name": "Alpha"], ["id": "gone", "status": "DELETING"]],
          "nextPageToken": "continue",
        ]
      }
      if url == iamBase + "serviceAccounts" {
        precondition(body?["folderId"] as? String == "folder")
        return ["done": true, "response": ["id": "account"]]
      }
      if url == compute + "instances/server:updateAccessBindings" {
        let changes = body?["accessBindingDeltas"] as! [Object]
        let b = changes[0]["accessBinding"] as! Object
        precondition(changes.count == 1 && changes[0]["action"] as? String == "ADD")
        precondition(b["roleId"] as? String == "compute.operator")
        precondition((b["subject"] as? [String: String])?["id"] == "account")
        return ["done": true]
      }
      if url == iamBase + "keys" {
        precondition(body?["serviceAccountId"] as? String == "account")
        return ["key": ["serviceAccountId": "account", "id": "keyid"], "privateKey": "dummy"]
      }
      fatalError("unexpected call")
    }
    let clouds = try await api.list(resources + "clouds", "clouds", "test")
    precondition(clouds.map { $0.id } == ["first", "second"])
    let account = try await api.account("folder", "demo", "test")
    try await api.grant(account, "server", "test")
    let data = try await api.credential(account, "test")
    let key = try JSONDecoder().decode(Key.self, from: data)
    precondition(
      key.service_account_id == account && key.private_key == "dummy" && key.id == "keyid")
    precondition(urls.count == 5)
    print("Cloud selection, VM-scoped permissions and key conversion passed")
  }
}
