import AppKit
import CryptoKit
import Foundation

struct Transfer: Sendable {
  let received: Int64
  let expected: Int64
  let speed: Double
  var fraction: Double? { expected > 0 ? min(1, Double(received) / Double(expected)) : nil }
  var percent: String? { fraction.map { String(Int($0 * 100)) + "%" } }
  var amount: String {
    func mb(_ bytes: Int64) -> String {
      (Double(bytes) / 1_000_000).formatted(.number.precision(.fractionLength(1)))
    }
    return expected > 0 ? "\(mb(received)) of \(mb(expected)) MB" : "\(mb(received)) MB"
  }
  var rate: String {
    guard speed > 0 else { return "" }
    return speed < 1_000_000
      ? "\(Int(speed/1000)) KB/s"
      : (speed / 1_000_000).formatted(.number.precision(.fractionLength(1))) + " MB/s"
  }
}
enum LoginProgress: Sendable {
  case stage(String)
  case downloading(Transfer)
}
typealias LoginReporter = @MainActor (LoginProgress) -> Void
private final class FileTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
  let events = AsyncThrowingStream<Transfer, Error>.makeStream(bufferingPolicy: .bufferingNewest(1))
  let target: URL
  private var lastTime = ProcessInfo.processInfo.systemUptime
  private var lastBytes: Int64 = 0
  private var speed: Double = 0
  init(target: URL) { self.target = target }
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData: Int64,
    totalBytesWritten count: Int64, totalBytesExpectedToWrite total: Int64
  ) {
    let now = ProcessInfo.processInfo.systemUptime
    let seconds = now - lastTime
    guard lastBytes == 0 || seconds >= 0.2 || count == total else { return }
    if seconds >= 0.2 {
      let sample = Double(max(0, count - lastBytes)) / seconds
      speed = speed == 0 ? sample : 0.65 * speed + 0.35 * sample
    }
    lastTime = now
    lastBytes = count
    events.continuation.yield(Transfer(received: count, expected: total, speed: speed))
  }
  func urlSession(
    _ session: URLSession, downloadTask: URLSessionDownloadTask,
    didFinishDownloadingTo location: URL
  ) {
    do {
      guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
        throw Issue("Could not download yc. Try again.")
      }
      try files.moveItem(at: location, to: target)
    } catch { events.continuation.finish(throwing: error) }
  }
  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    events.continuation.finish(throwing: error)
  }
}
enum BrowserLogin {
  static let version = "1.58.0"
  #if arch(arm64)
    static let platform = "arm64"
    static let checksum = "55738ba44e27e7b04bdaf04f988d1f5e7d77152dea2d174e0f7cdfe755a08e38"
  #else
    static let platform = "amd64"
    static let checksum = "d8fbda70d16187a2a540f6b44ab41d041a46c5f6337ecd2c4390c1e59941a391"
  #endif
  static func verify(_ file: URL) throws -> Bool {
    let bytes = try Data(contentsOf: file, options: .mappedIfSafe)
    return SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined() == checksum
  }
  static func download(_ url: URL, to target: URL, report: @escaping LoginReporter) async throws {
    let transfer = FileTransfer(target: target)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForResource = 1200
    let session = URLSession(configuration: configuration, delegate: transfer, delegateQueue: nil)
    defer { session.invalidateAndCancel() }
    let task = session.downloadTask(with: url)
    task.resume()
    try await withTaskCancellationHandler(
      operation: {
        for try await sample in transfer.events.stream {
          try Task.checkCancellation()
          await report(.downloading(sample))
        }
        try Task.checkCancellation()
      }, onCancel: { task.cancel() })
  }
  static func install(_ report: @escaping LoginReporter) async throws -> URL {
    let dir = support.appendingPathComponent("Tools")
    try privateFolder(dir)
    let target = dir.appendingPathComponent("yc-" + version + "-" + platform)
    await report(.stage("Checking the installed yc client…"))
    if files.isExecutableFile(atPath: target.path), try verify(target) { return target }
    let url = URL(
      string: "https://storage.yandexcloud.net/yandexcloud-yc/release/" + version + "/darwin/"
        + platform + "/yc")!
    let temp = dir.appendingPathComponent(UUID().uuidString + ".part")
    defer { try? files.removeItem(at: temp) }
    await report(.stage("Connecting to the Yandex download server…"))
    try await download(url, to: temp, report: report)
    await report(.stage("Verifying the yc checksum…"))
    guard try verify(temp) else {
      throw Issue("The yc checksum did not match. Download it again.")
    }
    try Task.checkCancellation()
    await report(.stage("Installing yc…"))
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: temp.path)
    if files.fileExists(atPath: target.path) {
      _ = try files.replaceItemAt(target, withItemAt: temp)
    } else {
      try files.moveItem(at: temp, to: target)
    }
    return target
  }
  static func token(_ report: @escaping LoginReporter) async throws -> String {
    let cli = try await install(report)
    try Task.checkCancellation()
    await report(.stage("Starting yc and opening your browser…"))
    return try await perform(cli, report: report)
  }
  // Only react to prompts in the private, version-pinned CLI profile.
  static func prompt(_ text: String) -> String? {
    let lower = text.lowercased()
    if lower.contains("press 'enter' to continue") { return "\n" }
    if lower.contains("default compute zone") || lower.contains("default availability zone")
      || lower.contains("configure a default zone") || lower.contains("[y/n]")
    {
      return "n\n"
    }
    if lower.contains("numeric choice") {
      let list = lower.components(separatedBy: .newlines)
      if let row = list.first(where: {
        $0.range(of: #"^\s*\[\d+\]"#, options: .regularExpression) != nil && !$0.contains("create")
          && !$0.contains("new profile") && !$0.contains("re-initialize")
      }),
        let end = row.firstIndex(of: "]"), let begin = row.firstIndex(of: "["), begin < end,
        let n = Int(row[row.index(after: begin)..<end])
      {
        return String(n) + "\n"
      }
      return nil
    }
    return nil
  }
  static func perform(
    _ cli: URL, report: @escaping LoginReporter = { _ in },
    open: @escaping @MainActor (URL) -> Bool = { NSWorkspace.shared.open($0) }
  ) async throws -> String {
    let dir = files.temporaryDirectory.appendingPathComponent("Runnel-" + UUID().uuidString)
    try privateFolder(dir)
    defer { try? files.removeItem(at: dir) }
    let env = [
      "HOME": dir.path, "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LANG": "en_US.UTF-8",
      "TMPDIR": dir.path, "TERM": "dumb",
    ]
    func launch(_ args: [String], merge: Bool) throws -> (Process, Pipe, Pipe) {
      let p = Process()
      let input = Pipe()
      let output = Pipe()
      p.executableURL = cli
      p.environment = env
      p.arguments = args
      p.currentDirectoryURL = dir
      p.standardInput = input
      p.standardOutput = output
      p.standardError = merge ? output : FileHandle.nullDevice
      try p.run()
      return (p, input, output)
    }
    let (p, input, out) = try launch(["init", "--no-browser"], merge: true)
    let deadline = Task.detached {
      try await Task.sleep(nanoseconds: 300_000_000_000)
      if p.isRunning { p.terminate() }
    }
    defer {
      deadline.cancel()
      if p.isRunning { p.terminate() }
    }
    try await withTaskCancellationHandler(
      operation: {
        var line = ""
        var text = ""
        var opened = false
        for try await byte in out.fileHandleForReading.bytes {
          try Task.checkCancellation()
          guard byte < 128 else { continue }
          let char = Character(UnicodeScalar(byte))
          line.append(char)
          if char == "\n" {
            if !opened, let url = authURL(line) {
              opened = true
              let ok = await open(url)
              if ok { await report(.stage("Finish signing in to Yandex in your browser.")) }
              guard ok else { throw Issue("Could not open the browser for sign-in.") }
            }
            text += line
            line = ""
            if text.count > 16000 { text = String(text.suffix(8000)) }
          }
          if char == ":" || char == "]" || char == "." || char == "?" || char == ">" || char == "\n"
          {
            if let reply = prompt(text + line) {
              try input.fileHandleForWriting.write(contentsOf: Data(reply.utf8))
              text = ""
              line = ""
            }
          }
        }
        try Task.checkCancellation()
        p.waitUntilExit()
        guard opened && p.terminationStatus == 0 else {
          throw Issue(
            "Sign-in incomplete. Check your cloud and folder access and billing account.")
        }
      }, onCancel: { if p.isRunning { p.terminate() } })
    deadline.cancel()
    try Task.checkCancellation()
    await report(.stage("Requesting a temporary Yandex Cloud token…"))
    let (read, stdin, stdout) = try launch(["iam", "create-token", "--no-browser"], merge: false)
    stdin.fileHandleForWriting.closeFile()
    let guardTime = Task.detached {
      try await Task.sleep(nanoseconds: 30_000_000_000)
      if read.isRunning { read.terminate() }
    }
    defer { guardTime.cancel() }
    let data = stdout.fileHandleForReading.readDataToEndOfFile()
    read.waitUntilExit()
    let value = String(decoding: data, as: UTF8.self).trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard read.terminationStatus == 0, value.count > 30, !value.contains(where: { $0.isWhitespace })
    else { throw Issue("No IAM token returned. Sign in again.") }
    return value
  }
  static func authURL(_ line: String) -> URL? {
    guard
      let part = line.split(whereSeparator: { $0.isWhitespace }).first(where: {
        $0.hasPrefix("https://auth.yandex.cloud/")
      }),
      let url = URL(string: String(part)), url.host == "auth.yandex.cloud",
      url.path == "/oauth/authorize",
      let redirect = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(
        where: { $0.name == "redirect_uri" })?.value,
      let callback = URL(string: redirect), callback.scheme == "http", callback.host == "127.0.0.1"
    else { return nil }
    return url
  }
}
