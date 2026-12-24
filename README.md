# Runnel

Open a dedicated Chrome window with a Russian IP from your own Yandex Cloud VM. Your usual Chrome windows and other Mac apps keep their existing connection.

[Download Runnel for macOS](https://github.com/vlaloban/Runnel/releases/latest/download/Runnel.zip) · [Release notes](https://github.com/vlaloban/Runnel/releases/latest) · [Watch the 25-second walkthrough](https://raw.githubusercontent.com/vlaloban/Runnel/main/docs/runnel.mp4)

[![Runnel walkthrough showing sign-in, VM creation, IP verification, Chrome and shutdown](docs/demo.gif)](https://raw.githubusercontent.com/vlaloban/Runnel/main/docs/runnel.mp4)

## Which traffic goes where?

```mermaid
flowchart LR
    subgraph mac[Your Mac]
        A[Runnel Chrome profile] -->|SOCKS5 on localhost| B[SSH client]
        C[Regular Chrome and other apps]
    end
    B -->|Encrypted SSH tunnel| D[Yandex Cloud VM in Russia]
    D -->|VM public IP| E[Websites]
    C -->|Usual connection| E
    classDef routed fill:#123959,color:#fff,stroke:#39bfa5
    class A,B,D routed
```

Runnel sets a proxy when it launches Chrome. The boundary is the **Chrome profile**. Every tab and additional window in that profile shares the tunnel. Runnel leaves macOS routes, DNS settings and system proxies alone. You do not need a VPN client or a Chrome extension.

SSH protects the connection up to the VM. Use HTTPS for the connection to the website. Runnel has no system-wide kill switch. The local SOCKS port accepts connections from other processes on your Mac that know its address.

## Get started

You need macOS 14 or later on Apple silicon or Intel, Google Chrome, and a Yandex Cloud account with billing enabled. Choose a subnet in Russia that allows SSH on TCP port 22 from your Mac.

1. Unzip the download, move Runnel to Applications and open it.
2. Choose **Sign in with Yandex** or **Import JSON**. Browser sign-in downloads and verifies the official Yandex Cloud CLI on first use. JSON import uses an authorized service account key and skips the CLI.
3. Choose a cloud, folder and subnet. Review the VM and costs, then choose **Create and start**. Runnel reuses a saved local server profile if one exists.
4. Wait for **Tunnel connected**. Select **Check** to compare the exit IP with the VM address. **Open Chrome** opens the dedicated profile on an IP check page.
5. When finished, choose **Stop server** and wait for **Stopped**. Next time, choose **Start server**. Runnel reconnects with the new IP.

**Quitting Runnel leaves the VM running.** Stopping it releases its dynamic IPv4 address. The disk still incurs charges. Outbound traffic can cost extra. Review [Yandex Cloud pricing](https://yandex.cloud/en/prices) before creating resources. The VM is preemptible, so sessions can end unexpectedly. To retire it, delete the VM and check remaining disks, service accounts and keys in the cloud console.

## Screenshots

<p>
  <img src="docs/welcome.png" alt="Sign in with Yandex or import a JSON key" width="46%" align="top">
  <img src="docs/connected.png" alt="Tunnel connected with a verified exit IP and an Open Chrome button" width="46%" align="top">
</p>

The screenshots and silent [MP4 walkthrough](docs/runnel.mp4) use the app's views with sample data. The example IP is reserved for documentation.

## Permissions and local data

- Setup needs permission to read the selected resources, create a VM with a disk and public IP, and read its serial output for the initial SSH host key. Browser sign-in also creates a service account and authorized key and grants `compute.operator` on this VM. Imported credentials retain their existing permissions.
- Runnel saves the cloud key in macOS Keychain. **Settings** > **Remove key** removes that local copy. It leaves the original JSON file, cloud credentials and VM intact.
- New installs keep the SSH identity, pinned host key and Chrome data in `~/Library/Application Support/Runnel/`. Earlier installations keep their existing `CloudTunnel` directory and Keychain identifiers. Keep this directory private.
- Runnel checks the exit IP through [ipify](https://www.ipify.org/) and requests approximate network details from [IPinfo](https://ipinfo.io/). Different databases can report different cities and providers. The IP comparison is independent of those labels.

## Updates

The signed release uses [Sparkle](https://sparkle-project.org/) to check GitHub Releases automatically. Use **Runnel > Check for Updates…** to check now or **Automatically Check for Updates** to change the preference. You choose when to install an update. For GitHub notifications, select **Watch > Custom > Releases**.

## Build from source

Install the Xcode command line tools and Python 3, then run the following from the project directory.

```sh
./test.sh
./build.sh
open build/Runnel.app
```

The default build targets your Mac, uses ad hoc signing and omits the updater. Tests use an isolated Keychain service and a local HTTP server. They do not create cloud resources.

For an official release, increment both bundle versions in `build.sh`, set `SIGN_IDENTITY` to a Developer ID Application identity and `NOTARY_PROFILE` to a notarytool Keychain profile, then run `./release.sh`. Publish the generated ZIP, checksum and appcast together on the matching GitHub release. Forks must replace the feed URL, signing public key and release repository before distributing their own builds.
