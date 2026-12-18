// Where a game goes: an SD card's drive, the console's FTP program, nx2-flow's own receiver, or a folder of this computer.

import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../app_state.dart';
import '../card/card_type.dart';
import '../card/console_card.dart';
import '../card/drives.dart';
import '../extract/run.dart';

/// What asking the console for its card's type came to.
enum Asked { no, asking, silent, answered }

class Destination extends ChangeNotifier {
  Destination(AppState s) {
    card.text = s.prefs.get('lastSd', '');
    final host = s.prefs.get('ftpHost', '');
    ftp.text = host.isEmpty ? '' : '$host:${s.prefs.get('ftpPort', 5000)}';
    ftpUser.text = s.prefs.get('ftpUser', '');
    receiver.text = s.prefs.get('receiverHost', host);
    for (final c in [card, folder, ftp, ftpUser, ftpPassword, receiver]) {
      c.addListener(_changed);
    }
    findCards().then((f) {
      found = f;
      _changed();
    });
    _look();
  }

  ExtractTo _to = ExtractTo.card;
  ExtractTo get to => _to;
  set to(ExtractTo v) {
    if (v != _to) _said = CardType.unknown; // (what was said was of the other place's card)
    _to = v;
    _changed();
  }

  final card = TextEditingController(), folder = TextEditingController();
  final ftp = TextEditingController(), ftpUser = TextEditingController(), ftpPassword = TextEditingController();
  final receiver = TextEditingController();
  List<FoundCard> found = [];
  bool _gone = false;

  /// The card's type, as this computer says it of one put in it, and nx2-flow of the console's.
  CardType type = CardType.unknown;
  Object? _typeOf; // (what it is the type of)
  Asked asked = Asked.no;
  Timer? _wait;

  /// What the user says it is, where nothing else does.
  CardType _said = CardType.unknown;
  CardType get said => _said;
  set said(CardType v) {
    _said = v;
    _changed();
  }

  bool get typeKnown => type != CardType.unknown;
  CardType get cardType => typeKnown ? type : _said;

  void _changed() {
    if (_gone) return;
    _look();
    notifyListeners();
  }

  Object get _what => local ?? (to, address, ftpUser.text, ftpPassword.text);

  Future<void> _look() async {
    final what = _what;
    if (what == _typeOf) return;
    _typeOf = what;
    _wait?.cancel();
    type = CardType.unknown;
    asked = Asked.no;
    if (!given) return;
    if (local == null) {
      // (not at each letter of an address)
      _wait = Timer(const Duration(milliseconds: 1200), ask);
      return;
    }
    final t = await cardTypeOf(local!);
    if (_gone || what != _typeOf) return;
    type = t;
    notifyListeners();
  }

  /// Asks the console what its card is (again).
  Future<void> ask() async {
    _wait?.cancel();
    if (_gone || local != null || !given) return;
    final what = _typeOf = _what;
    final (host, port) = address;
    type = CardType.unknown;
    asked = Asked.asking;
    notifyListeners();
    final t = to == ExtractTo.ftp ? await ftpCardType(place.ftp(wait: 4)) : await receiverCardType(host, port);
    if (_gone || what != _typeOf) return;
    type = t ?? CardType.unknown;
    asked = t == null ? Asked.silent : Asked.answered;
    notifyListeners();
  }

  /// What is known of the console's card, in words.
  String get consoleCard => switch (asked) {
    Asked.no => 'Card type: not known yet.',
    Asked.asking => 'Card type: asking the console…',
    Asked.silent => 'Card type: not known (nothing answers there).',
    Asked.answered when !typeKnown => 'Card type: not known (this nx2-flow doesn\'t say it).',
    Asked.answered =>
      to == ExtractTo.ftp ? 'Card type: ${type.label}, as nx2-flow last saw it.' : 'Card type: ${type.label}, as nx2-flow says.',
  };

  /// The drive or folder of this computer, when it is one.
  String? get local => switch (to) {
    ExtractTo.card => card.text.trim(),
    ExtractTo.folder => folder.text.trim(),
    _ => null,
  };

  bool get given => (local ?? (to == ExtractTo.ftp ? ftp : receiver).text.trim()).isNotEmpty;

  (String, int) get address {
    if (local != null) return ('', 0);
    final port = to == ExtractTo.ftp ? 5000 : 28302;
    var t = (to == ExtractTo.ftp ? ftp : receiver).text.trim().replaceFirst(RegExp(r'^\w+://'), '');
    if (t.endsWith('/')) t = t.substring(0, t.length - 1);
    final colon = t.lastIndexOf(':');
    return colon > 0 ? (t.substring(0, colon), int.tryParse(t.substring(colon + 1)) ?? port) : (t, port);
  }

  /// What is wrong with it, before anything starts.
  String? get problem {
    final path = local;
    return path != null && !Directory(path).existsSync() ? '$path isn\'t there' : null;
  }

  Place get place {
    final (host, port) = address;
    return Place(to, path: local ?? '', host: host, port: port, user: ftpUser.text.trim(), password: ftpPassword.text);
  }

  @override
  void dispose() {
    _gone = true;
    _wait?.cancel();
    for (final c in [card, folder, ftp, ftpUser, ftpPassword, receiver]) {
      c.dispose();
    }
    super.dispose();
  }
}

class DestinationBox extends StatelessWidget {
  const DestinationBox({super.key, required this.d, required this.working, required this.folderHint});
  final Destination d;
  final bool working;
  final String folderHint;

  Widget _field(TextEditingController c, String label, String hint, {bool hidden = false}) => TextField(
    controller: c,
    enabled: !working,
    obscureText: hidden,
    decoration: InputDecoration(labelText: label, hintText: hint, border: const OutlineInputBorder(), isDense: true),
  );

  Widget _cardRow(TextStyle? small) => Row(
    children: [
      Flexible(child: Text(d.consoleCard, style: small)),
      IconButton(
        onPressed: working || d.asked == Asked.asking || !d.given ? null : d.ask,
        icon: const Icon(Icons.refresh, size: 18),
        tooltip: 'Ask the console again',
        visualDensity: VisualDensity.compact,
      ),
    ],
  );

  Widget _dirRow(TextEditingController c, String label, String hint) => Row(
    children: [
      Expanded(child: _field(c, label, hint)),
      const SizedBox(width: 8),
      OutlinedButton(
        onPressed: working
            ? null
            : () async {
                final dir = await getDirectoryPath();
                if (dir != null) c.text = dir;
              },
        child: const Text('Choose…'),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: d,
    builder: (context, _) {
      final small = Theme.of(context).textTheme.bodySmall;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (k, label, icon) in const [
                (ExtractTo.card, 'SD card', Icons.sd_card_outlined),
                (ExtractTo.ftp, 'FTP', Icons.wifi),
                (ExtractTo.receiver, 'nx2-flow\'s Transfer screen', Icons.swap_horiz),
                (ExtractTo.folder, 'A folder', Icons.folder_outlined),
              ])
                ChoiceChip(
                  avatar: Icon(icon, size: 18),
                  label: Text(label),
                  selected: d.to == k,
                  onSelected: working ? null : (_) => d.to = k,
                ),
            ],
          ),
          const SizedBox(height: 12),
          switch (d.to) {
            ExtractTo.card => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (d.found.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final f in d.found)
                          ActionChip(
                            avatar: const Icon(Icons.sd_card, size: 18),
                            label: Text(f.path),
                            onPressed: working ? null : () => d.card.text = f.path,
                          ),
                      ],
                    ),
                  ),
                _dirRow(d.card, 'The card\'s drive', 'E:\\  or  /Volumes/SWITCH'),
                const SizedBox(height: 4),
                Text(
                  'Goes in the menu\'s games folder.${d.card.text.trim().isEmpty ? '' : ' Card type: ${d.type.label}.'}',
                  style: small,
                ),
              ],
            ),
            ExtractTo.folder => _dirRow(d.folder, 'The folder', folderHint),
            ExtractTo.ftp => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _field(d.ftp, 'The console\'s FTP program', '192.168.0.100:5000'),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: _field(d.ftpUser, 'User (optional)', 'anonymous')),
                    const SizedBox(width: 8),
                    Expanded(child: _field(d.ftpPassword, 'Password (optional)', '', hidden: true)),
                  ],
                ),
                const SizedBox(height: 4),
                _cardRow(small),
              ],
            ),
            ExtractTo.receiver => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _field(d.receiver, 'The console\'s address', '192.168.0.100'),
                const SizedBox(height: 4),
                Text(
                  'Open nx2-flow\'s Transfer screen on the console (the signal button, or Settings > Transfer > Receive files from a computer) and '
                  'leave it open until this ends: it shows the address.',
                  style: small,
                ),
                _cardRow(small),
              ],
            ),
          },
        ],
      );
    },
  );
}
