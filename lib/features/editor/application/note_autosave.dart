import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/utils/debouncer.dart';

typedef WriteNote = Future<void> Function();

final noteWritesProvider = Provider((ref) => NoteWrites());

/// A fila sobrevive à troca de painel. Notas diferentes não bloqueiam entre si.
class NoteWrites {
  final _tails = <String, Future<void>>{};

  Future<void> enqueue(String id, WriteNote write) {
    final previous = _tails[id] ?? Future<void>.value();
    final result = previous.then((_) => write());
    // A falha é enviada ao editor, sem impedir a próxima revisão.
    final tail = result.then<void>((_) {}, onError: (Object _) {});
    _tails[id] = tail;
    unawaited(tail.then((_) {
      if (identical(_tails[id], tail)) _tails.remove(id);
    }));
    return result;
  }

  Future<void> waitFor(String id) async {
    while (_tails.containsKey(id)) {
      await _tails[id];
    }
  }

  Future<void> drain() async {
    while (_tails.isNotEmpty) {
      await Future.wait(_tails.values.toList());
    }
  }
}

enum SaveStatus { saved, saving, error }

/// O conteúdo é capturado ao terminar o intervalo de digitação, antes de
/// liberar o editor. A fila só retém dados prontos para gravar.
class NoteAutosave {
  NoteAutosave(Duration delay, this.queue, this.onChanged)
      : _debouncer = Debouncer(delay: delay);

  final Debouncer _debouncer;
  final NoteWrites queue;
  final void Function() onChanged;
  Future<void> _inFlight = Future<void>.value();
  int _revision = 0;
  bool _disposed = false;
  SaveStatus status = SaveStatus.saved;
  Future<void> Function()? _retry;

  void schedule(String id, WriteNote Function() snapshot) {
    final revision = ++_revision;
    _retry = null;
    _setStatus(SaveStatus.saving);
    _debouncer.run(() => _inFlight = _save(id, revision, snapshot));
  }

  Future<void> _save(
      String id, int revision, WriteNote Function() snapshot) async {
    try {
      final write = snapshot();
      await queue.enqueue(id, write);
      if (revision == _revision) _setStatus(SaveStatus.saved);
    } catch (_) {
      if (!_disposed && revision == _revision) {
        _retry = () => _save(id, revision, snapshot);
        _setStatus(SaveStatus.error);
      }
    }
  }

  void _setStatus(SaveStatus value) {
    if (_disposed || status == value) return;
    status = value;
    onChanged();
  }

  Future<void> flush() async {
    final retry = _retry;
    if (retry != null) {
      _retry = null;
      _setStatus(SaveStatus.saving);
      _inFlight = retry();
    }
    await _debouncer.flush();
    await _inFlight;
  }

  void dispose() {
    _disposed = true;
    _retry = null;
    _debouncer.dispose();
  }
}
