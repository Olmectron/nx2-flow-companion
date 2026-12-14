// What an address of this computer is on: a cable, Wi-Fi, or a network that is only inside it. Told by the adapter's name, and
// on a Mac, whose names ("en0") say nothing, by what the system says each one is.

import 'dart:io';

/// Windows names its adapters in words; Linux "wlan0", "wlp3s0", "wlo1", "wlx001122334455".
bool wirelessName(String adapter) =>
    RegExp(r'wi-?fi|wlan|wireless|inal[aá]mbric|802\.11', caseSensitive: false).hasMatch(adapter) ||
    RegExp(r'^wl[a-z]*\d').hasMatch(adapter);

/// A network inside this computer, or a private tunnel: no console is on it.
bool innerName(String adapter) =>
    RegExp(
      r'vethernet|virtual|vmware|vbox|docker|loopback|wireguard|tailscale|zerotier|hamachi',
      caseSensitive: false,
    ).hasMatch(adapter) ||
    RegExp(r'^(lo\d*$|br-|veth|virbr|lxc|lxd|podman|cni|tun|tap|utun|wg|zt|vnic|vmnet)').hasMatch(adapter);

/// The Wi-Fi devices of a Mac, from `networksetup -listallhardwareports`.
Set<String> macWifi(String ports) => {
  for (final m in RegExp(r'Hardware Port: (?:Wi-Fi|AirPort)[^\n]*\nDevice: (\S+)').allMatches(ports)) m.group(1)!,
};

Future<Set<String>> wifiOfThisMac() async {
  if (!Platform.isMacOS) return const {};
  try {
    final r = await Process.run('/usr/sbin/networksetup', const ['-listallhardwareports']);
    return macWifi(r.stdout as String);
  } catch (_) {
    return const {};
  }
}
