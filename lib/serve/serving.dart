// What the window knows of the game server and of the network of its own. The server runs in an isolate, so that a
// window being drawn never keeps a game waiting for its files; the network of its own is a few small answers, and runs here.

import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/foundation.dart';

import 'awake.dart';
import 'game_server.dart';
import 'lone_network.dart';
import 'nets.dart';

/// One of this computer's addresses on a local network.
class LocalNet {
  LocalNet(this.adapter, this.address, {bool? wireless}) : wireless = wireless ?? wirelessName(adapter);
  final String adapter, address;
  final bool wireless;

  /// A network inside this computer (a virtual machine's): no console is on it.
  bool get inner => innerName(adapter);
}

/// Networks given in place of this computer's own (for the guide's pictures, made by a test).
List<LocalNet>? pretendNets;

/// This computer's addresses on private networks, the cabled ones first.
Future<List<LocalNet>> localNets() async {
  if (pretendNets != null) return pretendNets!;
  final out = <LocalNet>[];
  try {
    final mac = await wifiOfThisMac();
    for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
      for (final a in i.addresses) {
        if (isPrivateAddress(a)) out.add(LocalNet(i.name, a.address, wireless: mac.contains(i.name) ? true : null));
      }
    }
  } catch (_) {}
  int rank(LocalNet n) => n.inner ? 2 : (n.wireless ? 1 : 0);
  out.sort((a, b) => rank(a) != rank(b) ? rank(a) - rank(b) : a.address.compareTo(b.address));
  return out;
}

List<LocalNet> likelyNets(List<LocalNet> nets) {
  final cabled = nets.where((n) => !n.wireless && !n.inner).toList();
  return cabled.isNotEmpty ? cabled : nets.where((n) => !n.inner).toList();
}

(List<LocalNet>, bool) netsAgain(List<LocalNet> nets, List<String> adapters) {
  if (adapters.isEmpty) {
    final likely = likelyNets(nets);
    return (likely, likely.any((n) => !n.wireless));
  }
  final again = nets.where((n) => adapters.contains(n.adapter)).toList();
  return (again, adapters.every((a) => again.any((n) => n.adapter == a)));
}

void _keep(List<String> log, String text) {
  final now = DateTime.now();
  String two(int v) => '$v'.padLeft(2, '0');
  log.add('${two(now.hour)}:${two(now.minute)}:${two(now.second)}  $text');
  if (log.length > 300) log.removeRange(0, log.length - 300);
}

/// A console's connection, as the server's isolate tells of it.
class PeerLine {
  PeerLine(this.peer, this.name, this.reads, this.bytes);
  final String peer, name;
  final int reads, bytes;
}

class GameServing extends ChangeNotifier {
  bool running = false, starting = false;
  String folder = '';
  String? problem;

  String? waiting;
  List<String> listening = [];
  int port = kServePort;
  int connections = 0, reads = 0, bytes = 0;

  /// Bytes a second, over the last second or so.
  double rate = 0;
  List<PeerLine> peers = [];
  final log = <String>[];

  Isolate? _isolate;
  SendPort? _control;
  ReceivePort? _events;
  Completer<void>? _stopped;
  int _lastBytes = 0;
  DateTime _lastAt = DateTime.now();

  Future<void> start(String folder, List<String> addresses, {int port = kServePort}) async {
    if (running || starting) return;
    starting = true;
    problem = waiting = null;
    this.folder = folder;
    connections = reads = bytes = _lastBytes = 0;
    rate = 0;
    peers = [];
    notifyListeners();
    final events = _events = ReceivePort();
    final started = Completer<void>();
    _stopped = Completer<void>();
    events.listen((m) {
      if (m is! Map) return;
      if (m['control'] case final SendPort control) _control = control;
      if (m['log'] case final String text) _keep(log, text);
      if (m['started'] case final List on) {
        listening = on.cast<String>();
        this.port = m['port'] as int;
        running = true;
        starting = false;
        keepAwake(true);
        if (!started.isCompleted) started.complete();
      }
      if (m['failed'] case final String why) {
        problem = why;
        _keep(log, why);
        if (!started.isCompleted) started.complete();
        _ended();
      }
      if (m['stats'] case final List st) {
        connections = st[0] as int;
        reads = st[1] as int;
        bytes = st[2] as int;
        peers = [for (final l in st[3] as List) PeerLine(l[0] as String, l[1] as String, l[2] as int, l[3] as int)];
        final now = DateTime.now();
        final ms = now.difference(_lastAt).inMilliseconds;
        if (ms >= 900) {
          rate = (bytes - _lastBytes) * 1000 / ms;
          _lastBytes = bytes;
          _lastAt = now;
        }
      }
      if (m['stopped'] == true) _ended();
      notifyListeners();
    });
    try {
      _isolate = await Isolate.spawn(_serveMain, [events.sendPort, folder, addresses, port], errorsAreFatal: true);
      _isolate!.addOnExitListener(events.sendPort, response: const {'stopped': true});
    } catch (e) {
      problem = 'the server couldn\'t be started ($e)';
      _ended();
      notifyListeners();
      return;
    }
    await started.future;
  }

  void waitFor(String? what) {
    if (waiting == what) return;
    waiting = what;
    notifyListeners();
  }

  void gaveUp(String why) {
    waiting = null;
    problem = why;
    _keep(log, why);
    notifyListeners();
  }

  void _ended() {
    if (running) keepAwake(false);
    running = starting = false;
    listening = [];
    peers = [];
    rate = 0;
    _control = null;
    _isolate = null;
    _events?.close();
    _events = null;
    if (_stopped != null && !_stopped!.isCompleted) _stopped!.complete();
  }

  Future<void> stop() async {
    final stopped = _stopped;
    if (!running && !starting) return;
    _control?.send('stop');
    // (an isolate that doesn't answer is ended all the same)
    await stopped?.future.timeout(
      const Duration(seconds: 3),
      onTimeout: () {
        _isolate?.kill(priority: Isolate.immediate);
        _ended();
      },
    );
    notifyListeners();
  }
}

/// The server's isolate: [to, folder, addresses, port].
Future<void> _serveMain(List<Object?> args) async {
  final to = args[0] as SendPort;
  final control = ReceivePort();
  to.send({'control': control.sendPort});
  final GameServer server;
  try {
    server = GameServer(args[1] as String, port: args[3] as int, say: (t) => to.send({'log': t}));
    await server.start((args[2] as List).cast<String>());
  } catch (e) {
    to.send({'failed': e is FileSystemException ? 'the folder can\'t be read (${e.message})' : 'it can\'t listen: $e'});
    control.close();
    return;
  }
  to.send({'started': server.listening, 'port': server.port});
  var told = '';
  final timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
    final st = [
      server.connections,
      server.reads,
      server.bytes,
      [
        for (final c in server.peers) [c.peer, c.name, c.reads, c.bytes],
      ],
    ];
    if ('$st' != told || server.peers.isNotEmpty) to.send({'stats': st});
    told = '$st';
  });
  await for (final m in control) {
    if (m == 'stop') break;
  }
  timer.cancel();
  await server.stop();
  control.close();
  to.send({'stopped': true});
}

class LoneNetworking extends ChangeNotifier {
  LoneNetworking() {
    _network = LoneNetwork(
      say: (t) {
        _keep(log, t);
        notifyListeners();
      },
    );
  }

  late final LoneNetwork _network;
  bool starting = false;
  String? problem;
  final log = <String>[];

  bool get running => _network.running;
  String get address => _network.address;
  Map<String, String> get leases => _network.leases;

  Future<void> start(String address) async {
    if (running || starting) return;
    starting = true;
    problem = null;
    notifyListeners();
    try {
      problem = await checkAdapter(address);
      if (problem == null) await _network.start(address);
    } catch (e) {
      problem = e is SocketException ? e.message : '$e';
    }
    if (problem != null) _keep(log, 'not started: $problem');
    starting = false;
    notifyListeners();
  }

  Future<void> stop() async {
    await _network.stop();
    _keep(log, 'stopped');
    notifyListeners();
  }
}
