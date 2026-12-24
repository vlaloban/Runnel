import Combine
import SwiftUI
#if RELEASE_UPDATES
import Sparkle
#endif
import UniformTypeIdentifiers

struct Dashboard: View {
  @ObservedObject var m: Model
  @State private var stop = false
  func row(_ icon: String, _ title: String, _ detail: String) -> some View {
    HStack(spacing: 12) {
      Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Color.accentColor).frame(
        width: 36, height: 36
      ).background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
      VStack(alignment: .leading, spacing: 4) {
        Text(title).font(.headline)
        Text(detail).font(.callout).foregroundStyle(.secondary)
      }
      Spacer()
    }
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      VStack(alignment: .leading, spacing: 16) {
        HStack {
          Label(m.machine?.name ?? "Server", systemImage: "server.rack").font(.headline).lineLimit(
            1)
          Spacer()
          Circle().fill(m.state == "RUNNING" ? Color.mint : Color.white.opacity(0.45)).frame(
            width: 9, height: 9)
          Text(m.title)
        }
        VStack(alignment: .leading, spacing: 5) {
          Text(m.machine.map { $0.ip.isEmpty ? "No IP assigned" : $0.ip } ?? "No IP assigned").font(
            .system(size: 28, weight: .medium, design: .monospaced)
          ).textSelection(.enabled)
          Text(m.machine?.zone ?? "Yandex Cloud").foregroundStyle(.white.opacity(0.85))
        }
        HStack {
          Button(m.state == "RUNNING" ? "Stop server" : "Start server") {
            if m.state == "RUNNING" { stop = true } else { m.update("start") }
          }.buttonStyle(.borderedProminent).tint(.blue).controlSize(.large).disabled(
            m.busy || !["RUNNING", "STOPPED"].contains(m.state))
          Spacer()
          Link("Yandex Cloud console", destination: m.console).foregroundStyle(.white)
        }
      }.foregroundStyle(.white).padding(20).background(
        LinearGradient(
          colors: [
            Color(red: 0.07, green: 0.14, blue: 0.27), Color(red: 0.1, green: 0.29, blue: 0.44),
          ], startPoint: .topLeading, endPoint: .bottomTrailing),
        in: RoundedRectangle(cornerRadius: 17))
      VStack(spacing: 14) {
        HStack {
          row(
            "lock.shield", m.online ? "Tunnel connected" : "Tunnel offline",
            "SSH · " + (m.profile?.proxy ?? ""))
          if m.checking {
            ProgressView().controlSize(.small)
            Text(m.online ? "Checking…" : "Connecting…").foregroundStyle(.secondary)
          } else {
            Button(m.online ? "Check" : "Connect") {
              m.update(m.online ? "check" : "connect")
            }.disabled(
              m.busy || m.state != "RUNNING")
          }
        }
        if m.online {
          VStack(alignment: .leading, spacing: 6) {
            if m.lookingUpNetwork {
              Text("Looking up city and network…").foregroundStyle(.secondary)
            } else if let network = m.network, network.ip == m.machine?.ip {
              HStack {
                Label(
                  network.location.isEmpty ? "City unavailable" : network.location,
                  systemImage: "mappin.and.ellipse")
                Spacer()
                Link("IPinfo", destination: URL(string: "https://ipinfo.io/" + network.ip)!).font(
                  .caption)
              }
              HStack {
                Label(network.operatorName ?? "Network unavailable", systemImage: "network")
                  .textSelection(.enabled)
                Spacer()
                if let asn = network.asn {
                  Link(asn, destination: URL(string: "https://stat.ripe.net/" + asn)!)
                    .monospacedDigit()
                }
              }
            } else {
              Text("IP verified. Network details unavailable.").foregroundStyle(.secondary)
            }
          }.font(.callout).frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(
              Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
        if !m.checkResult.isEmpty {
          Label(
            m.checkResult,
            systemImage: m.online ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
          )
          .font(.callout).monospacedDigit().foregroundStyle(m.online ? Color.green : Color.red)
          .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
        }
        Divider()
        HStack {
          row("globe", "Google Chrome", "Dedicated profile")
          Button("Open Chrome") { m.update("open") }.buttonStyle(.borderedProminent).disabled(
            m.busy || !m.online)
        }
        Divider()
        HStack {
          row(
            "key.fill", "Yandex Cloud key",
            m.key.isEmpty ? "Verification required" : "Keychain · …" + m.key)
          Button("Settings") { m.edit() }.disabled(m.busy)
        }
      }.padding(16).background(.background, in: RoundedRectangle(cornerRadius: 14))
    }.alert("Stop server?", isPresented: $stop) {
      Button("Cancel", role: .cancel) {}
      Button("Stop", role: .destructive) { m.update("stop") }
    } message: {
      Text(
        "This disconnects the tunnel and releases the dynamic IP. Disk charges continue.")
    }
  }
}
struct Panel: View {
  @StateObject private var m = Model()
  let timer = Timer.publish(every: 10, on: .main, in: .common).autoconnect()
  @State private var tick = 0
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack {
        Text("Runnel").font(.system(size: 25, weight: .bold))
        Spacer()
        if m.busy && !m.checking { ProgressView().controlSize(.small) }
        if !m.editing && m.hasCredential && m.profile != nil {
          Text(m.updated).monospacedDigit().foregroundStyle(.secondary)
          Button {
            m.update()
          } label: {
            Image(systemName: "arrow.clockwise")
          }.help("Refresh").disabled(m.busy)
        }
      }
      if m.editing {
        Setup(model: m)
      } else if !m.hasCredential || m.profile == nil {
        VStack(spacing: 16) {
          Image(systemName: "key").font(.largeTitle).foregroundStyle(Color.accentColor)
          Text(m.hasCredential ? "No server configured" : "No key saved").font(.title2.bold())
          Button("Set up connection") { m.edit() }.controlSize(.large).buttonStyle(
            .borderedProminent)
        }.padding(30).frame(maxWidth: .infinity).background(
          .background, in: RoundedRectangle(cornerRadius: 16))
      } else {
        Dashboard(m: m)
      }
      Group {
        if m.editing {
          EmptyView()
        } else if m.busy {
          Text(m.progress)
        } else if !m.error.isEmpty {
          Text(m.error).foregroundStyle(.red).textSelection(.enabled)

        } else if !m.hasCredential || m.profile == nil {
          Text(
            "Set up a connection to manage the server. Removing the key leaves the VM running."
          )
        } else if m.state == "STOPPED" {
          Text(
            "The tunnel connects automatically on startup. Yandex Cloud still charges for disk storage while the server is off."
          )
        } else if m.profile?.pendingPin == true {
          Text(
            "First boot can take a few minutes. If it takes longer, check cloud-init and the VM serial console."
          )
        } else if m.state == "RUNNING" && !m.online {
          Text("Check the public IPv4 address, SSH access, keys and local port.")
        } else {
          Text(
            "Only the dedicated Chrome profile uses the tunnel. Quitting Runnel leaves the VM running and billable."
          )
        }
      }.font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        .frame(minHeight: 38, alignment: .topLeading)
    }.padding(24).frame(width: 530)
      .onAppear {
        m.load()
        NSApp.activate(ignoringOtherApps: true)
      }
      .onReceive(timer) { _ in
        tick += 1
        if !m.editing && (m.error.isEmpty || m.awaitingPowerStatus)
          && (m.awaitingPowerStatus || m.profile?.pendingPin == true || tick % 3 == 0
            || ["STARTING", "STOPPING", "PROVISIONING"].contains(m.state))
        {
          m.update()
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification))
    { _ in m.tunnel.close() }
  }
}
@main struct Runnel: App {
  #if RELEASE_UPDATES
    private let updates = SPUStandardUpdaterController(
      startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
  #endif
  var body: some Scene {
    Window("Runnel", id: "main") { Panel() }.windowResizability(.contentSize).windowStyle(
      .hiddenTitleBar)
      #if RELEASE_UPDATES
        .commands {
          CommandGroup(after: .appInfo) {
            Button("Check for Updates…") { updates.checkForUpdates(nil) }
            Toggle("Automatically Check for Updates", isOn: Binding(
              get: { updates.updater.automaticallyChecksForUpdates },
              set: { updates.updater.automaticallyChecksForUpdates = $0 }))
          }
        }
      #endif
  }
}
