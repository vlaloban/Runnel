import Foundation

@main struct TransferChecks {
  @MainActor static func main() async throws {
    let dir = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try privateFolder(dir)
    defer { try? files.removeItem(at: dir) }
    let base = CommandLine.arguments[1]
    for scenario in ["known", "unknown", "cancel", "failure"] {
      let target = dir.appendingPathComponent(scenario)
      var updates = [Transfer]()
      do {
        try await Task {
          try await BrowserLogin.download(URL(string: base + "/" + scenario)!, to: target) { step in
            if case .downloading(let sample) = step {
              updates.append(sample)
              if scenario == "cancel" { withUnsafeCurrentTask { $0?.cancel() } }
            }
          }
        }.value
        precondition(scenario == "known" || scenario == "unknown")
        precondition(updates.count > 1 && updates.contains { $0.speed > 0 })
        if scenario == "known" {
          precondition(updates.last?.percent == "100%" && updates.first?.percent != "100%")
        } else {
          precondition(updates.allSatisfy { $0.fraction == nil })
        }
        let data = try Data(contentsOf: target)
        precondition(data.count == 1_048_576)
      } catch {
        guard scenario == "failure" || scenario == "cancel" else { throw error }
        precondition(!files.fileExists(atPath: target.path))
      }
      print(scenario, "passed")
    }
  }
}
