import Combine
import Foundation

@MainActor final class Onboarding: ObservableObject {
  enum Step { case welcome, location, review }
  @Published var step = Step.welcome
  @Published var clouds: [Choice] = []
  @Published var folders: [Choice] = []
  @Published var networks: [Choice] = []
  @Published var cloud = ""
  @Published var folder = ""
  @Published var subnet = ""
  @Published var fallback = ""
  @Published var status = ""
  @Published var transfer: Transfer?
  @Published var problem = ""
  @Published var authorizing = false
  @Published var existing: Machine?

  @Published var accountID = ""
  @Published var committing = false
  private var auth = ""
  private var imported: Data?
  private var newKey: Data?
  private var granted = false
  private let api = Bootstrap()
  private var work: Task<Void, Never>?
  let identifier = "runnel-" + String(UUID().uuidString.lowercased().prefix(8))
  var browser: Bool { imported == nil }
  var busy: Bool { !status.isEmpty }
  var network: Choice? { networks.first { $0.id == subnet } }
  func cancel() {
    work?.cancel()
    work = nil
    auth = ""
    imported = nil
    newKey = nil
    authorizing = false
    transfer = nil
    status = ""
  }
  func run(_ text: String, _ job: @escaping @MainActor () async throws -> Void) {
    guard !busy else { return }
    problem = ""
    status = text
    work = Task {
      defer {
        transfer = nil
        status = ""
        work = nil
        authorizing = false
        committing = false
      }
      do { try await job() } catch is CancellationError {} catch {
        if !Task.isCancelled { problem = error.localizedDescription }
      }
    }
  }
  func begin(_ model: Model, json: URL? = nil) {
    run(json == nil ? "Preparing sign-in…" : "Checking key…") { [self] in
      imported = nil
      auth = ""
      problem = ""
      if let json {
        let info = try json.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard info.isRegularFile == true, (info.fileSize ?? 0) < 32768 else {
          throw Issue("Choose a small JSON key file.")
        }
        let d = try Data(contentsOf: json)
        auth = try await model.access(d)
        imported = d
      } else {
        authorizing = true
        auth = try await BrowserLogin.token { [weak self] message in
          guard let self, self.authorizing else { return }
          switch message {
          case .stage(let label):
            self.transfer = nil
            self.status = label
          case .downloading(let sample):
            self.transfer = sample
            self.status = "Downloading yc"
          }
        }
        authorizing = false
      }
      try Task.checkCancellation()
      status = "Checking cloud access…"
      try await loadChoices(model)
    }
  }
  func loadChoices(_ model: Model) async throws {
    if let p = model.profile {
      status = "Checking access to the saved server…"
      let vm = try Machine(try await call(p.endpoint, auth), expected: p.instance)
      existing = vm
      folder = vm.folder
      step = .review
      return
    }
    status = "Loading clouds…"
    if browser {
      clouds = try await api.list(resources + "clouds", "clouds", auth)
      cloud = clouds.first?.id ?? ""
      step = .location
      if !cloud.isEmpty { try await loadFolders() }
    } else {
      step = .location
      if let data = imported, let k = try? JSONDecoder().decode(Key.self, from: data),
        validID(k.service_account_id),
        let sa = try? await call(iamBase + "serviceAccounts/" + k.service_account_id, auth),
        let id = sa["folderId"] as? String, validID(id)
      {
        folder = id
        fallback = id
        try await loadNetworks()
      }
    }
  }
  func loadFolders() async throws {
    folders = []
    folder = ""
    networks = []
    subnet = ""
    fallback = ""
    guard validID(cloud) else { return }
    folders = try await api.list(resources + "folders?cloudId=" + cloud, "folders", auth)
    folder = folders.first?.id ?? ""
    if !folder.isEmpty { try await loadNetworks() }
  }
  func loadNetworks() async throws {
    networks = []
    subnet = ""
    guard validID(folder) else { throw Issue("Check the folder ID.") }
    networks = try await api.list(subnetsAPI + "?folderId=" + folder, "subnets", auth)
    subnet = networks.first?.id ?? ""
    if networks.isEmpty {
      throw Issue(
        "No accessible subnets in this folder. Choose a different folder or create a subnet in the console."
      )
    }
  }
  func complete(_ model: Model) {
    run("Checking settings…") { [self] in
      committing = true
      var profile = model.profile
      if profile == nil {
        guard network != nil, validID(folder) else { throw Issue("Select a subnet first.") }
        status = "Creating a billable VM…"
        do {
          let p = try await provision(
            subnet: subnet, name: identifier, token: auth, port: Profile().port,
            expectedFolder: folder)
          model.profile = p
          profile = p
        } catch {
          throw Issue(
            error.localizedDescription + " Before retrying, check the console for VM " + identifier
              + ".")
        }
      }
      guard let p = profile else { throw Issue("VM profile missing.") }
      if browser {
        if existing == nil {
          status = "Waiting for the VM…"
          for _ in 0..<60 {
            let vm = try Machine(try await call(p.endpoint, auth), expected: p.instance)
            guard vm.folder == folder else { throw Issue("The VM folder changed.") }
            if ["RUNNING", "STOPPED"].contains(vm.state) {
              existing = vm
              break
            }
            if vm.state == "ERROR" { break }
            try await Task.sleep(nanoseconds: 2_000_000_000)
          }
          guard existing != nil else {
            throw Issue("VM created. Check its status in the console and retry access setup.")
          }
        }
        if accountID.isEmpty {
          status = "Creating a service account…"
          accountID = try await api.account(folder, identifier, auth)
        }
        if !granted {
          status = "Assigning compute.operator to the selected VM…"
          try await api.grant(accountID, p.instance, auth)
          granted = true
        }
        if newKey == nil {
          status = "Requesting a service account key…"
          newKey = try await api.credential(accountID, auth)
        }
      }
      guard let key = imported ?? newKey else { throw Issue("No key returned.") }
      status = "Checking server permissions…"
      let access = try await model.access(key)
      for attempt in 0...8 {
        do {
          _ = try Machine(try await call(p.endpoint, access), expected: p.instance)
          break
        } catch {
          if attempt == 8 { throw error }
          try await Task.sleep(nanoseconds: 2_000_000_000)
        }
      }
      try Vault.save(key)
      auth = ""
      imported = nil
      newKey = nil
      model.activate(p)
    }
  }
}
