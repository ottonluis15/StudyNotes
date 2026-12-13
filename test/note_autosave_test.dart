import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/features/editor/application/note_autosave.dart';

void main() {
  test('grava revisões da mesma nota em ordem, sem bloquear outra nota',
      () async {
    final queue = NoteWrites();
    final gate = Completer<void>();
    final events = <String>[];
    final first = queue.enqueue('a', () async {
      events.add('início');
      await gate.future;
      events.add('primeira');
    });
    final second = queue.enqueue('a', () async {
      events.add('segunda');
    });
    await queue.enqueue('b', () async {
      events.add('outra');
    });
    expect(events, ['início', 'outra']);
    gate.complete();
    await queue.waitFor('a');
    await Future.wait([first, second]);
    expect(events, ['início', 'outra', 'primeira', 'segunda']);
  });

  test('agrupa mudanças e captura o conteúdo antes de liberar o editor',
      () async {
    final queue = NoteWrites();
    final pending = Completer<void>();
    final blocker = queue.enqueue('nota', () => pending.future);
    final saver = NoteAutosave(const Duration(milliseconds: 600), queue, () {});
    var source = 'final';
    final results = <String>[];
    saver.schedule(
        'nota',
        () => () async {
              results.add('antigo');
            });
    saver.schedule('nota', () {
      final copy = source;
      return () async {
        results.add(copy);
      };
    });
    final flush = saver.flush();
    saver.dispose();
    source = 'descartado';
    pending.complete();
    await Future.wait([flush, blocker, queue.drain()]);
    expect(results, ['final']);
  });

  test('falha pode ser repetida e não bloqueia a próxima alteração', () async {
    final queue = NoteWrites();
    final saver = NoteAutosave(const Duration(milliseconds: 600), queue, () {});
    addTearDown(saver.dispose);
    var attempts = 0;
    saver.schedule(
        'a',
        () => () async {
              if (++attempts == 1) throw StateError('sem espaço');
            });
    await saver.flush();
    expect(saver.status, SaveStatus.error);
    await saver.flush();
    expect(saver.status, SaveStatus.saved);
    expect(attempts, 2);
  });
}
