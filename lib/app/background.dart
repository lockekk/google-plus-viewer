import 'dart:async';
import 'dart:isolate';

import '../l10n/l10n.dart';

/// Runs [task] in a new isolate, forwarding its progress messages; the
/// returned job can be cancelled (the isolate is killed). The isolate uses
/// the app's current language for any text it makes.
class BackgroundJob<T> {
  BackgroundJob._(this.result, this._isolate);
  final Future<T> result;
  final Future<Isolate> _isolate;

  Future<void> cancel() async => (await _isolate).kill(priority: Isolate.immediate);

  static BackgroundJob<T> start<T>(Future<T> Function(void Function(Object?) progress) task, void Function(Object?) onProgress) {
    final done = Completer<T>();
    final port = ReceivePort();
    final errors = ReceivePort();
    final exit = ReceivePort();
    void finish() {
      port.close();
      errors.close();
      exit.close();
    }

    port.listen((m) {
      if (m is _Done) {
        if (!done.isCompleted) done.complete(m.value as T);
        finish();
      } else {
        onProgress(m);
      }
    });
    errors.listen((e) {
      final l = e as List;
      if (!done.isCompleted) done.completeError(l[0] ?? 'Unknown error', StackTrace.fromString('${l[1]}'));
      finish();
    });
    exit.listen((_) {
      // The result may still be in flight on the other port.
      Future<void>.delayed(const Duration(milliseconds: 300), () {
        if (!done.isCompleted) done.completeError(const _Cancelled());
        finish();
      });
    });
    final iso = Isolate.spawn<List<Object?>>(
      _entry<T>,
      [port.sendPort, task, languageCode],
      onError: errors.sendPort,
      onExit: exit.sendPort,
    );
    return BackgroundJob._(done.future, iso);
  }
}

Future<void> _entry<T>(List<Object?> m) async {
  final send = m[0] as SendPort;
  final task = m[1] as Future<T> Function(void Function(Object?));
  useLanguage(m[2] as String);
  final v = await task(send.send);
  send.send(_Done(v));
}

class _Done {
  _Done(this.value);
  final Object? value;
}

class _Cancelled implements Exception {
  const _Cancelled();
  @override
  String toString() => 'Cancelled';
}

bool isCancelled(Object e) => e is _Cancelled;
