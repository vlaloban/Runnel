import Foundation

// Only public SSH material belongs in instance metadata.
func cloudConfig(_ publicKey: String) throws -> String {
  let line = try hostKey(publicKey)
  return """
    #cloud-config
    ssh_pwauth: false
    packages: [iptables]
    write_files:
      - path: /usr/local/sbin/runnel-filter
        permissions: '0755'
        content: |
          #!/bin/sh
          set -eu
          user=browserproxy
          for net in 0.0.0.0/8 10.0.0.0/8 100.64.0.0/10 127.0.0.0/8 169.254.0.0/16 172.16.0.0/12 192.168.0.0/16 224.0.0.0/4; do
            iptables -I OUTPUT -m owner --uid-owner "$user" -d "$net" -j REJECT
          done
          for ns in $(awk '/^nameserver / && $2 ~ /^[0-9.]+$/ {print $2}' /etc/resolv.conf); do
            for proto in udp tcp; do
              iptables -I OUTPUT -m owner --uid-owner "$user" -p "$proto" -d "$ns" --dport 53 -j ACCEPT
            done
          done
          ip6tables -I OUTPUT -m owner --uid-owner "$user" -j REJECT
      - path: /etc/systemd/system/runnel-filter.service
        content: |
          [Unit]
          After=network-online.target
          Wants=network-online.target
          [Service]
          Type=oneshot
          RemainAfterExit=yes
          ExecStart=/usr/local/sbin/runnel-filter
          [Install]
          WantedBy=multi-user.target
      - path: /etc/ssh/sshd_config.d/60-browserproxy.conf
        content: |
          Match User browserproxy
            AuthorizedKeysFile none
            AuthorizedKeysCommand /usr/local/sbin/runnel-authorize
            AuthorizedKeysCommandUser root
            AuthenticationMethods publickey
            AllowTcpForwarding local
            AllowStreamLocalForwarding no
            MaxSessions 0
            AllowAgentForwarding no
            PermitTTY no
            X11Forwarding no
          Match all
      - path: /usr/local/sbin/runnel-authorize
        permissions: '0755'
        content: |
          #!/bin/sh
          set -eu
          systemctl is-active --quiet runnel-filter
          echo 'restrict,port-forwarding \(line)'
    runcmd:
      - |
        set -eu
        id browserproxy >/dev/null 2>&1 || useradd -m -s /usr/sbin/nologin browserproxy
        systemctl daemon-reload
        systemctl enable --now runnel-filter
        /usr/sbin/sshd -t
        systemctl reload ssh
        echo > /dev/ttyS0
        echo "CLOUDTUNNEL_HOST $(cat /etc/ssh/ssh_host_ed25519_key.pub)" > /dev/ttyS0
    """
}
func requestBody(
  name: String, subnet: String, folder: String, zone: String, image: String, size: Int64,
  publicKey: String
) throws -> [String: Any] {
  guard matches(name, "[a-z][a-z0-9-]{1,61}[a-z0-9]"),
    [subnet, folder, zone, image].allSatisfy(validID), size > 0
  else { throw Issue("Check the new VM name and subnet details.") }
  return [
    "name": name, "folderId": folder, "zoneId": zone, "platformId": "standard-v2",
    "resourcesSpec": ["cores": "2", "memory": "536870912", "coreFraction": "5"],
    "schedulingPolicy": ["preemptible": true],
    "bootDiskSpec": [
      "autoDelete": true,
      "diskSpec": ["typeId": "network-hdd", "size": String(size), "imageId": image],
    ] as [String: Any],
    "networkInterfaceSpecs": [
      ["subnetId": subnet, "primaryV4AddressSpec": ["oneToOneNatSpec": ["ipVersion": "IPV4"]]]
        as [String: Any]
    ],
    "metadata": ["user-data": try cloudConfig(publicKey)],
  ]
}
func provision(subnet: String, name: String, token: String, port: Int, expectedFolder: String)
  async throws -> Profile
{
  guard validID(subnet) else { throw Issue("Check the subnet ID.") }
  let network = try await call("https://vpc.api.cloud.yandex.net/vpc/v1/subnets/" + subnet, token)
  let image = try await call(
    compute + "images:latestByFamily?folderId=standard-images&family=debian-13", token)
  guard let folder = network["folderId"] as? String, folder == expectedFolder,
    let zone = network["zoneId"] as? String,
    let imageID = image["id"] as? String, let size = Int64(image["minDiskSize"] as? String ?? ""),
    size <= 5 * 1024 * 1024 * 1024
  else { throw Issue("Subnet or Debian 13 image for a 5 GB disk unavailable.") }
  var profile = Profile()
  profile.port = port
  try privateFolder(profile.directory)
  profile.identity = profile.directory.appendingPathComponent("identity").path
  let gen = Process()
  gen.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
  gen.arguments = ["-q", "-t", "ed25519", "-N", "", "-C", "runnel", "-f", profile.identity]
  try gen.run()
  gen.waitUntilExit()
  guard gen.terminationStatus == 0 else { throw Issue("Could not create an SSH key.") }
  let pub = try String(contentsOfFile: profile.identity + ".pub", encoding: .utf8)
  let body = try requestBody(
    name: name, subnet: subnet, folder: folder, zone: zone, image: imageID, size: size,
    publicKey: pub)
  let op = try await call(compute + "instances", token, body: body)
  guard let meta = op["metadata"] as? [String: Any], let instance = meta["instanceId"] as? String,
    validID(instance)
  else { throw Issue("Check the console for a new VM before retrying.") }
  profile.instance = instance
  profile.pendingPin = true
  try profile.save()
  return profile
}
