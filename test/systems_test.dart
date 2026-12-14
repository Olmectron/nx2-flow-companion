// What differs between Windows, macOS and Linux, tried on any of them.

import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nx2_flow_companion/serve/awake.dart';
import 'package:nx2_flow_companion/serve/nets.dart';
import 'package:nx2_flow_companion/serve/serving.dart';
import 'package:nx2_flow_companion/ui/pick.dart';

void main() {
  test('Wi-Fi is known by its name on Windows and Linux', () {
    for (final n in ['Wi-Fi', 'WLAN 2', 'Conexión de red inalámbrica', 'wlan0', 'wlp3s0', 'wlo1', 'wlx00c0caab1234']) {
      expect(LocalNet(n, '192.168.1.2').wireless, isTrue, reason: n);
    }
    for (final n in ['Ethernet', 'Ethernet 2', 'enp5s0', 'eno1', 'eth0', 'enx00e04c360101', 'en0']) {
      final l = LocalNet(n, '192.168.1.2');
      expect(l.wireless || l.inner, isFalse, reason: n);
    }
  });

  test('a network inside the computer is known by its name', () {
    for (final n in ['vEthernet (WSL)', 'docker0', 'lo', 'br-1a2b3c', 'virbr0', 'veth12ab', 'tun0', 'utun3', 'tailscale0', 'Tailscale', 'vmnet8']) {
      expect(innerName(n), isTrue, reason: n);
    }
    expect(innerName('bridge100'), isFalse); // (a Mac that shares its network over a cable: a console may be there)
  });

  test('a Mac says which of its devices is Wi-Fi', () {
    const said = '\nHardware Port: Ethernet\nDevice: en0\nEthernet Address: 00:00:00:00:00:00\n\n'
        'Hardware Port: Wi-Fi\nDevice: en1\nEthernet Address: 00:00:00:00:00:01\n\nHardware Port: Thunderbolt Bridge\nDevice: bridge0\n';
    expect(macWifi(said), {'en1'});
    expect(LocalNet('en1', '10.0.0.2', wireless: true).wireless, isTrue);
  });

  test('on Linux a file is found whatever the case of its ending', () {
    final t = linuxTypes(const [XTypeGroup(label: 'Games', extensions: ['nsp', '001'])]);
    expect(t.first.extensions, ['nsp', 'NSP', '001']);
    expect(t.last.allowsAny, isTrue);
    expect(linuxTypes(const []), isEmpty);
    expect(linuxTypes(const [XTypeGroup(label: 'NUP parts')]).length, 1);
  });

  test('the computer is kept awake, and let go', () async {
    expect(awakeCommand('macos', 7), ['/usr/bin/caffeinate', '-i', '-w', '7']);
    expect(awakeCommand('linux', 7), contains('--pid=7'));
    expect(awakeCommand('windows', 7), isNull);
    await keepAwake(true);
    await keepAwake(false);
    expect(pid, isPositive);
  });
}
