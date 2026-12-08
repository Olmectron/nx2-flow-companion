import 'package:flutter/material.dart';

import '../transfer/queue.dart';
import 'scope.dart';

class TransferPage extends StatelessWidget {
  const TransferPage({super.key});

  @override
  Widget build(BuildContext context) {
    final s = AppScope.of(context);
    final q = s.queue;
    return ListenableBuilder(
      listenable: q,
      builder: (context, _) {
        final t = Theme.of(context);
        final sent = q.items.where((i) => i.state == SendState.sent).length;
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 16, 24, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          q.items.isEmpty
                              ? 'Nothing to send'
                              : '${q.waiting} waiting (${humanSize(q.bytesLeft)}) · $sent sent · ${q.failed} failed',
                          style: t.textTheme.titleMedium,
                        ),
                        if (!s.connected && q.waiting > 0)
                          Text('They are sent once a card is connected', style: t.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  Flexible(
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        FilledButton.icon(
                          onPressed: q.running || q.waiting == 0 || !s.connected ? null : q.start,
                          icon: const Icon(Icons.upload),
                          label: const Text('Send now'),
                        ),
                        if (q.running)
                          OutlinedButton(onPressed: q.stopping ? null : q.stop, child: const Text('Stop')),
                        OutlinedButton(
                          onPressed: q.failed == 0 ? null : q.retryFailed,
                          child: const Text('Try the failed again'),
                        ),
                        TextButton(onPressed: sent == 0 ? null : q.clearFinished, child: const Text('Clear the sent')),
                        TextButton(
                          onPressed: q.running || q.waiting + q.failed == 0 ? null : q.removeWaiting,
                          child: const Text('Drop the waiting'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (q.items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                child: LinearProgressIndicator(value: q.progress, minHeight: 6, borderRadius: BorderRadius.circular(3)),
              ),
            Expanded(
              child: ListView.builder(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                itemCount: q.items.length,
                itemBuilder: (context, k) {
                  final i = q.items[q.items.length - 1 - k];
                  final icon = switch (i.state) {
                    SendState.waiting => Icon(Icons.schedule, color: t.colorScheme.outline),
                    SendState.sending => const SizedBox.square(dimension: 22, child: CircularProgressIndicator(strokeWidth: 2.5)),
                    SendState.sent => Icon(Icons.check_circle, color: t.colorScheme.primary),
                    SendState.failed => Icon(Icons.error, color: t.colorScheme.error),
                  };
                  return ListTile(
                    dense: true,
                    leading: icon,
                    title: Text(i.what),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${i.cardPath} · ${humanSize(i.size)}', maxLines: 1, overflow: TextOverflow.ellipsis),
                        if (i.state == SendState.sending)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: LinearProgressIndicator(value: i.size == 0 ? null : i.done / i.size),
                          ),
                        if (i.error != null) Text(i.error!, style: TextStyle(color: t.colorScheme.error)),
                      ],
                    ),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  }
}
