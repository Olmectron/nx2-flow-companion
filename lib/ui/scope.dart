import 'package:flutter/material.dart';

import '../app_state.dart';

class AppScope extends InheritedNotifier<AppState> {
  const AppScope({super.key, required AppState state, required super.child}) : super(notifier: state);

  static AppState of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
  static AppState read(BuildContext context) => context.getInheritedWidgetOfExactType<AppScope>()!.notifier!;
}

/// A page that needs a card says so when there is none.
class NeedsCard extends StatelessWidget {
  const NeedsCard({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    if (s.connected) return child;
    final t = Theme.of(context);
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.sd_card_alert_outlined, size: 56, color: t.colorScheme.outline),
          const SizedBox(height: 12),
          Text('Connect to the console\'s card first', style: t.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('On the Card page: the SD card in this computer, or FTP.', style: t.textTheme.bodyMedium),
        ],
      ),
    );
  }
}

void toast(BuildContext context, String text, {bool error = false}) {
  final t = Theme.of(context);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), backgroundColor: error ? t.colorScheme.error : null, behavior: SnackBarBehavior.floating),
  );
}

String humanSize(int bytes) {
  if (bytes >= 1 << 30) return '${(bytes / (1 << 30)).toStringAsFixed(1)} GB';
  if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
  return '${(bytes + 1023) >> 10} KB';
}

class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
    child: Text(text, style: Theme.of(context).textTheme.titleSmall?.copyWith(color: Theme.of(context).colorScheme.primary)),
  );
}
