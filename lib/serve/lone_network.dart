// A network of this computer and the console alone, over a cable between the two: the console only uses a network that
// gives it an address and passes its connection test, so this answers both, and nothing else. Inside the cable only:
//
//   DHCP (UDP 67)  the console's address, with this computer as its gateway and its name server
//   DNS  (UDP 53)  the connection test's names lead to this computer; every other name does not exist
//   HTTP (TCP 80)  the connection test is answered
//
// Nothing is forwarded and no internet is shared: the console reaches this computer and no further. It hands out
// addresses, which on a network that has a router would take that network's devices off it, so it only starts on an
// adapter whose address was set by hand and which has no gateway (checkAdapter). No Flutter here.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'game_server.dart' show isPrivateAddress;

/// Why the network of its own can't run on an adapter, or null when it can.
Future<String?> checkAdapter(String address) async {
  final InternetAddress ip;
  try {
    ip = InternetAddress(address);
  } on ArgumentError {
    return '"$address" isn\'t an address';
  }
  if (!isPrivateAddress(ip)) return '$address isn\'t an address of a private network (like 192.168.0.67)';
  if (!Platform.isWindows) return 'on Windows only, for now';
  // How the adapter got its address, its mask, and its gateways: said by Windows itself, the same in every language.
  final ProcessResult got;
  try {
    got = await Process.run('powershell', [
      '-NoProfile',
      '-NonInteractive',
      '-Command',
      '\$a = Get-NetIPAddress -AddressFamily IPv4 -IPAddress "$address" -ErrorAction Stop; '
          '\$r = Get-NetRoute -AddressFamily IPv4 -DestinationPrefix "0.0.0.0/0" -InterfaceIndex \$a.InterfaceIndex '
          '-ErrorAction SilentlyContinue; '
          'Write-Output ("NX2|" + \$a.PrefixOrigin + "|" + \$a.PrefixLength + "|" + ((\$r | ForEach-Object NextHop) -join ","))',
    ]).timeout(const Duration(seconds: 20));
  } catch (_) {
    return 'Windows couldn\'t be asked about this adapter, so it isn\'t known to be a cable to the console alone';
  }
  final line = '${got.stdout}'.split('\n').map((l) => l.trim()).firstWhere((l) => l.startsWith('NX2|'), orElse: () => '');
  final said = line.split('|');
  if (said.length != 4) {
    return 'Windows couldn\'t be asked about this adapter, so it isn\'t known to be a cable to the console alone';
  }
  if (said[3].isNotEmpty) {
    return 'this adapter\'s network has a router (${said[3]}): handing out addresses there would take its devices off '
        'the internet. This is for a cable that goes from this computer to the console and nowhere else';
  }
  if (said[1] != 'Manual') {
    return 'this adapter\'s address wasn\'t set by hand (Windows says: ${said[1]}), so something else on its network '
        'gives addresses. Set the cable adapter\'s address by hand first';
  }
  if (said[2] != '24') return 'this adapter\'s mask isn\'t 255.255.255.0 (it is /${said[2]}): set it so';
  return null;
}

class LoneNetwork {
  LoneNetwork({void Function(String text)? say}) : _say = say ?? ((_) {});

  final void Function(String) _say;
  RawDatagramSocket? _dhcp, _dns;
  HttpServer? _http;
  Uint8List _ip = Uint8List(4);
  String address = '';

  /// The addresses given, by the hardware address they were given to.
  final leases = <String, String>{};
  bool get running => _http != null;

  /// The port the connection test is answered on.
  int get httpBoundPort => _http?.port ?? 0;

  /// For the tests: other ports than a network's own (which only an administrator may take on some systems).
  int dhcpPort = 67, dnsPort = 53, httpPort = 80, dhcpAnswerPort = 68;
  String dhcpAnswerTo = '255.255.255.255';

  /// Starts on this computer's [serverAddress], which checkAdapter has passed.
  Future<void> start(String serverAddress) async {
    final ip = InternetAddress(serverAddress);
    address = serverAddress;
    _ip = ip.rawAddress;
    var what = 'DHCP (UDP port $dhcpPort)';
    try {
      final dhcp = _dhcp = await RawDatagramSocket.bind(ip, dhcpPort, reuseAddress: false);
      dhcp.broadcastEnabled = true;
      dhcp.listen((e) {
        if (e != RawSocketEvent.read) return;
        for (var d = dhcp.receive(); d != null; d = dhcp.receive()) {
          final reply = dhcpReply(d.data);
          if (reply != null) dhcp.send(reply, InternetAddress(dhcpAnswerTo), dhcpAnswerPort);
        }
      }, onError: (_) {});
      what = 'DNS (UDP port $dnsPort)';
      final dns = _dns = await RawDatagramSocket.bind(ip, dnsPort, reuseAddress: false);
      dns.listen((e) {
        if (e != RawSocketEvent.read) return;
        for (var d = dns.receive(); d != null; d = dns.receive()) {
          final reply = dnsReply(d.data, d.address.address);
          if (reply != null) dns.send(reply, d.address, d.port);
        }
      }, onError: (_) {});
      what = 'HTTP (TCP port $httpPort)';
      final http = _http = await HttpServer.bind(ip, httpPort);
      http.defaultResponseHeaders.clear();
      http.listen((request) async {
        try {
          final r = request.response;
          r.statusCode = 200;
          r.headers.set('Content-Type', 'text/plain', preserveHeaderCase: true);
          r.headers.set('X-Organization', 'Nintendo', preserveHeaderCase: true);
          r.headers.contentLength = 2;
          r.persistentConnection = false;
          r.write('ok');
          await r.close();
          _say(
            'HTTP: ${request.connectionInfo?.remoteAddress.address ?? '?'} ${request.method} '
            '${request.headers.host ?? '?'}${request.uri.path}: the connection test, answered',
          );
        } catch (_) {}
      }, onError: (_) {});
    } catch (e) {
      await stop();
      throw SocketException('$what can\'t be taken on $serverAddress: is another program using it? ($e)');
    }
    _say('answering DHCP, DNS and the connection test on $serverAddress');
  }

  Future<void> stop() async {
    _dhcp?.close();
    _dns?.close();
    final http = _http;
    _dhcp = _dns = null;
    _http = null;
    await http?.close(force: true);
  }

  String _leaseFor(String mac) {
    // x.y.z.100 on, or .10 on when this computer's own address is up there
    final first = _ip[3] >= 100 && _ip[3] < 160 ? 10 : 100;
    return leases.putIfAbsent(mac, () => '${_ip[0]}.${_ip[1]}.${_ip[2]}.${first + leases.length % 50}');
  }

  /// The answer to a DHCP request: an offer to a discovery, an acknowledgement to a request made of this server.
  Uint8List? dhcpReply(Uint8List data) {
    if (data.length < 240 || data[0] != 1) return null;
    if (data[236] != 0x63 || data[237] != 0x82 || data[238] != 0x53 || data[239] != 0x63) return null;
    final options = <int, Uint8List>{};
    for (var i = 240; i < data.length && data[i] != 255;) {
      if (data[i] == 0) {
        i++;
        continue;
      }
      if (i + 1 >= data.length) break;
      final length = data[i + 1];
      if (i + 2 + length > data.length) break;
      options[data[i]] = Uint8List.sublistView(data, i + 2, i + 2 + length);
      i += 2 + length;
    }
    final type = options[53] == null || options[53]!.isEmpty ? 0 : options[53]![0];
    final int answer;
    if (type == 1) {
      answer = 2; // (an offer)
    } else if (type == 3) {
      final asked = options[54];
      if (asked != null &&
          !(asked.length == 4 && asked[0] == _ip[0] && asked[1] == _ip[1] && asked[2] == _ip[2] && asked[3] == _ip[3])) {
        return null; // (asked of another server)
      }
      answer = 5; // (an acknowledgement)
    } else {
      return null;
    }
    final mac = [for (var k = 0; k < 6; k++) data[28 + k].toRadixString(16).padLeft(2, '0')].join(':');
    final given = _leaseFor(mac);
    final out = BytesBuilder();
    out.add([2, 1, 6, 0]);
    out.add(Uint8List.sublistView(data, 4, 8)); // (the request's id)
    out.add([0, 0]);
    out.add(Uint8List.sublistView(data, 10, 12)); // (its flags)
    out.add([0, 0, 0, 0]);
    out.add(InternetAddress(given).rawAddress);
    out.add(_ip);
    out.add(Uint8List.sublistView(data, 24, 28)); // (its relay)
    out.add(Uint8List.sublistView(data, 28, 44)); // (its hardware address)
    out.add(Uint8List(192));
    out.add([0x63, 0x82, 0x53, 0x63]);
    out.add([53, 1, answer]);
    out.add([54, 4, ..._ip]);
    out.add([51, 4, 0, 1, 0x51, 0x80]); // (a day)
    out.add([1, 4, 255, 255, 255, 0]);
    out.add([3, 4, ..._ip]);
    out.add([6, 4, ..._ip]);
    out.add([255]);
    _say('DHCP: ${answer == 2 ? 'offered' : 'gave'} $given to $mac');
    return out.toBytes();
  }

  static final _test = RegExp(r'(^|\.)(ctest|conntest)\.', caseSensitive: false);

  /// The answer to a name asked: this computer for the connection test's names, "no such name" for every other.
  Uint8List? dnsReply(Uint8List data, String from) {
    if (data.length < 17) return null;
    final labels = <String>[];
    var i = 12;
    while (i < data.length && data[i] != 0) {
      final length = data[i];
      if (length > 63 || i + 1 + length > data.length) return null;
      labels.add(ascii.decode(Uint8List.sublistView(data, i + 1, i + 1 + length), allowInvalid: true));
      i += 1 + length;
    }
    if (i + 5 > data.length) return null;
    final type = data[i + 1] << 8 | data[i + 2];
    final name = labels.join('.');
    final hit = _test.hasMatch(name);
    final answers = hit && type == 1;
    final out = BytesBuilder();
    out.add([data[0], data[1]]);
    final flags = 0x8580 | (hit ? 0 : 3);
    out.add([flags >> 8, flags & 0xff, 0, 1, 0, answers ? 1 : 0, 0, 0, 0, 0]);
    out.add(Uint8List.sublistView(data, 12, i + 5)); // (the question)
    if (answers) out.add([0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, ..._ip]);
    _say('DNS: $from asked for $name: ${answers ? 'this computer' : (hit ? 'nothing' : 'no such name')}');
    return out.toBytes();
  }
}
