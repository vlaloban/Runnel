import Foundation

@main struct LoginChecks {
  static func main() async throws {
    precondition(BrowserLogin.prompt("Press 'enter' to continue...") == "\n")
    precondition(
      BrowserLogin.prompt(
        "Please select cloud to use:\n [1] demo\n [2] Create a new cloud\nPlease enter your numeric choice:"
      ) == "1\n")
    precondition(BrowserLogin.prompt("Would you like to configure a default zone? [Y/n]") == "n\n")
    precondition(
      BrowserLogin.prompt("[1] Create a new cloud\nPlease enter your numeric choice:") == nil)
    precondition(
      BrowserLogin.authURL(
        "https://auth.yandex.cloud/oauth/authorize?redirect_uri=https://example.com") == nil)
    let temp = files.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try privateFolder(temp)
    defer { try? files.removeItem(at: temp) }
    let script = temp.appendingPathComponent("yc-fixture")
    let simulated = """
      #!/bin/sh
      set -eu
      if [ "$1" = init ]; then
        printf "Press 'enter' to continue..."
        read -r answer
        echo 'To continue, open the url in your browser: https://auth.yandex.cloud/oauth/authorize?redirect_uri=http%3A%2F%2F127.0.0.1%3A11111'
        for step in cloud folder; do
          echo "Please select $step to use:"
          echo " [1] example"
          printf "Please enter your numeric choice: "
          read -r answer
          test "$answer" = 1
        done
        printf 'Configure default compute zone? [Y/n]'
        read -r answer
        test "$answer" = n
        touch "$HOME/demo-login"
      else
        test -e "$HOME/demo-login"
        echo 'test-only-fake-credential-placeholder'
      fi
      """
    try simulated.write(to: script, atomically: true, encoding: .utf8)
    try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
    let mock = try await BrowserLogin.perform(script, open: { _ in true })
    precondition(mock == "test-only-fake-credential-placeholder")
    if CommandLine.arguments.count > 1 {
      let cli = URL(fileURLWithPath: CommandLine.arguments[1])
      let valid = try BrowserLogin.verify(cli)
      precondition(valid)
      do {
        _ = try await BrowserLogin.perform(cli, open: { _ in false })
        fatalError("browser should not open")
      } catch {
        guard error.localizedDescription.contains("open the browser") else { throw error }
      }
      print("Official yc generated a valid Yandex login URL, browser opening suppressed")
    }
    print("Login checks passed")
  }
}
