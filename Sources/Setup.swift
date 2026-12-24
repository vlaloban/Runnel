import SwiftUI
import UniformTypeIdentifiers

struct Setup: View {
  @ObservedObject var model: Model
  @StateObject private var wizard = Onboarding()
  @State private var remove = false
  @State private var confirm = false
  @State private var removed = false

  func choose() {
    let panel = NSOpenPanel()
    panel.title = "Yandex Cloud service account key"
    panel.allowedContentTypes = [.json]
    if panel.runModal() == .OK, let url = panel.url { wizard.begin(model, json: url) }
  }
  func option(_ title: String, _ detail: String, _ icon: String, _ execute: @escaping () -> Void)
    -> some View
  {
    Button(action: execute) {
      HStack(spacing: 14) {
        Image(systemName: icon).font(.system(size: 21)).foregroundStyle(Color.accentColor).frame(
          width: 34)
        VStack(alignment: .leading, spacing: 4) {
          Text(title).font(.system(size: 15, weight: .semibold))
          Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(
            horizontal: false, vertical: true)
        }
        Spacer()
        Image(systemName: "chevron.right").foregroundStyle(.secondary)
      }.padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14)).contentShape(
        Rectangle())
    }.buttonStyle(.plain)
  }
  var welcome: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(model.hasCredential ? "Connection settings" : "Connect to Yandex Cloud").font(
        .title2.bold())
      if model.hasCredential {
        HStack {
          Label("Key saved on this Mac", systemImage: "key.fill")
          Spacer()
          Button("Remove key…", role: .destructive) { remove = true }.foregroundStyle(.red)
        }.alert("Remove key from Keychain?", isPresented: $remove) {
          Button("Cancel", role: .cancel) {}
          Button("Remove key", role: .destructive) {
            model.removeCredential()
            removed = !model.hasCredential
          }
        } message: {
          Text(
            "This disconnects the tunnel. The JSON file and server profile stay on this Mac. The cloud key remains active and a running VM still incurs charges."
          )
        }
      }
      if removed { Text("Key removed from this Mac.").foregroundStyle(.secondary) }
      option(
        "Sign in with Yandex", "Sign in through your browser. Runnel creates a service account and key for you.",
        "person.crop.circle"
      ) { wizard.begin(model) }
      option(
        "Import JSON", "Use an existing authorized service account key.",
        "doc.badge.plus"
      ) { choose() }
      Text(
        model.profile == nil
          ? "You need a cloud, a subnet and an active billing account. Runnel asks before creating a server."
          : "This Mac already has a server profile. Runnel will check access to it without creating another VM."
      ).fixedSize(horizontal: false, vertical: true)
      Text(
        "The first browser sign-in downloads the official yc client (about 140 MB). JSON import skips this download."
      ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
  }
  var location: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Where should the server run?").font(.title2.bold())
      if !wizard.clouds.isEmpty {
        Picker(
          "Cloud",
          selection: Binding(
            get: { wizard.cloud },
            set: { id in
              wizard.cloud = id
              wizard.run("Loading folders…") { try await wizard.loadFolders() }
            })
        ) { forEachChoices(wizard.clouds) }
      }
      if !wizard.folders.isEmpty {
        Picker(
          "Folder",
          selection: Binding(
            get: { wizard.folder },
            set: { id in
              wizard.folder = id
              wizard.run("Loading subnets…") { try await wizard.loadNetworks() }
            })
        ) { forEachChoices(wizard.folders) }
      } else {
        Text("Copy the folder ID after /folders/ in the Yandex Cloud console URL.")
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          TextField("Folder ID", text: $wizard.fallback).textFieldStyle(.roundedBorder)
          Button("Find subnets") {
            wizard.folder = wizard.fallback.trimmingCharacters(in: .whitespacesAndNewlines)
            wizard.run("Loading subnets…") { try await wizard.loadNetworks() }
          }
        }
      }
      if !wizard.networks.isEmpty {
        Picker("Subnet", selection: $wizard.subnet) { forEachChoices(wizard.networks) }
        Text(
          "The subnet sets the zone. Allow inbound TCP on port 22 from this Mac."
        ).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
      }
      Link(
        "Open Yandex Cloud console", destination: URL(string: "https://console.yandex.cloud/")!)
      HStack {
        Spacer()
        Button("Continue") { wizard.step = .review }.buttonStyle(.borderedProminent).disabled(
          wizard.network == nil
            || (wizard.folders.isEmpty
              && wizard.folder != wizard.fallback.trimmingCharacters(in: .whitespacesAndNewlines))
        )
      }
    }
  }
  func forEachChoices(_ list: [Choice]) -> some View {
    ForEach(list) { item in Text(item.label + "  (" + item.id + ")").tag(item.id) }
  }
  var actionTitle: String { model.profile == nil ? "Create and start" : "Connect server" }
  var rights: String {
    if wizard.browser {
      return "Runnel will create the service account " + wizard.identifier
        + ". It gets compute.operator on this VM only, including start, stop and metadata access."
    }
    return "Runnel will use the selected key and leave service account permissions unchanged."
  }
  var review: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(model.profile == nil ? "New server" : "Existing server").font(.title2.bold())
      VStack(alignment: .leading, spacing: 7) {
        Text(wizard.existing?.name ?? wizard.identifier).font(.headline)
        Text("Folder " + wizard.folder).textSelection(.enabled)
        if let vm = wizard.existing {
          Text(vm.zone + " · " + vm.state)
        } else if let net = wizard.network {
          Text(net.label)
        }
        if model.profile == nil {
          Text("Debian 13 · 2 vCPUs at 5% · 512 MB · 5 GB HDD")
          Text(
            "Preemptible VM with dynamic IPv4. Yandex Cloud may stop it at any time and runs it for at most 24 hours."
          )
        } else {
          Text("No second VM will be created. A stopped server stays off.")
        }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(14).background(
        .background, in: RoundedRectangle(cornerRadius: 12))
      if model.profile == nil {
        Text(
          "Running the VM incurs compute and public IP charges. Disk charges continue while stopped. Outbound traffic may cost extra."
        ).fontWeight(.medium)
        Link(
          "Check Yandex Cloud pricing",
          destination: URL(string: "https://yandex.cloud/en/prices")!)
      }
      Text(rights)
      Text(
        "Runnel will save the key in macOS Keychain"
          + (model.hasCredential ? " in place of the current key." : ".")
          + " Runnel checks the exit IP via ipify and looks up the city and network via IPinfo."
      ).foregroundStyle(.secondary).font(.callout)
      HStack {
        if model.profile == nil { Button("Change folder") { wizard.step = .location } }
        Spacer()
        Button(actionTitle + "…") { confirm = true }.controlSize(.large).buttonStyle(
          .borderedProminent)
      }
    }.fixedSize(horizontal: false, vertical: true)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 15) {
      if !wizard.authorizing {
        Group {
          switch wizard.step {
          case .welcome: welcome
          case .location: location
          case .review: review
          }
        }.disabled(wizard.busy)
      } else {
        Text("Yandex sign-in").font(.title2.bold())
      }
      if wizard.busy {
        VStack(alignment: .leading, spacing: 12) {
          if let value = wizard.transfer {
            HStack {
              Label("Downloading yc " + BrowserLogin.version, systemImage: "arrow.down.circle")
              Spacer()
              Text(value.percent ?? "").monospacedDigit().foregroundStyle(Color.accentColor)
            }.font(.headline)
            if let fraction = value.fraction {
              ProgressView(value: fraction).progressViewStyle(.linear).accessibilityLabel(
                "Downloading yc")
            } else {
              ProgressView().progressViewStyle(.linear)
            }
            HStack {
              Text(value.amount)
              Spacer()
              Text(value.rate)
            }.monospacedDigit().font(.callout).foregroundStyle(.secondary)
          } else {
            HStack(spacing: 12) {
              ProgressView().controlSize(.small)
              Text(wizard.status).fixedSize(horizontal: false, vertical: true)
            }
          }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(16).background(
          .background, in: RoundedRectangle(cornerRadius: 12))
        if wizard.transfer != nil {
          Text("Runnel opens the sign-in page after verifying the file.")
            .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
      }
      if !wizard.problem.isEmpty || !model.error.isEmpty {
        Text(wizard.problem.isEmpty ? model.error : wizard.problem).foregroundStyle(.red)
          .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        Link("Check resources in the console", destination: model.console)
      }
      HStack {
        Button(
          wizard.transfer != nil
            ? "Cancel download" : (wizard.authorizing ? "Cancel sign-in" : "Back")
        ) {
          wizard.cancel()
          model.back()
        }.keyboardShortcut(.cancelAction).disabled(wizard.busy && !wizard.authorizing)
      }
    }.alert(
      model.profile == nil ? "Create a billable VM?" : "Connect to this VM?", isPresented: $confirm
    ) {
      Button("Cancel", role: .cancel) {}
      Button(actionTitle) { wizard.complete(model) }
    } message: {
      Text(
        (model.profile == nil
          ? "Yandex Cloud will start billing for a server in folder " + wizard.folder + ". " : "") + rights)
    }
    .onDisappear { wizard.cancel() }
  }
}
