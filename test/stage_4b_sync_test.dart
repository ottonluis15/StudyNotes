import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/daos/note_dao.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/data/sync/sync_engine.dart';
import 'package:study_notes/data/sync/sync_gateway.dart';
import 'package:study_notes/data/sync/sync_models.dart';
import 'package:study_notes/data/sync/sync_session_store.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/sync/presentation/sync_providers.dart';
import 'package:study_notes/features/sync/presentation/sync_settings_card.dart';

/// Servidor Supabase simulado em memória para testes multi-dispositivo determinísticos.
class _FakeCloudGateway implements RemoteSyncGateway {
  bool offline = false;
  int networkCalls = 0;
  int uploadCalls = 0;
  int _serverClock = 1000;

  final Map<String, Map<String, dynamic>> subjects = {};
  final Map<String, Map<String, dynamic>> tags = {};
  final Map<String, Map<String, dynamic>> mediaAssets = {};
  final Map<String, Map<String, dynamic>> notes = {};
  final Map<String, Map<String, dynamic>> noteTags = {};
  final Map<String, Map<String, dynamic>> noteBlocks = {};
  final Map<String, Map<String, dynamic>> drawingStrokes = {};
  final Map<String, Map<String, dynamic>> noteMediaRefs = {};
  final Map<String, Uint8List> storage = {};

  int _tick() => ++_serverClock;

  void _checkOnline() {
    networkCalls++;
    if (offline) {
      throw const SyncNetworkException(
        'Sem conexão com a internet.',
        isOffline: true,
      );
    }
  }

  @override
  Future<SyncSession> signInWithPassword({
    required String url,
    required String anonKey,
    required String email,
    required String password,
  }) async {
    _checkOnline();
    return SyncSession(
      accessToken: 'token-$email',
      refreshToken: 'refresh-$email',
      userId: 'user-1',
      email: email,
      expiresAtMs: DateTime.now().toUtc().millisecondsSinceEpoch + 3600000,
    );
  }

  @override
  Future<SyncSession> signUpWithPassword({
    required String url,
    required String anonKey,
    required String email,
    required String password,
  }) =>
      signInWithPassword(
        url: url,
        anonKey: anonKey,
        email: email,
        password: password,
      );

  @override
  Future<SyncSession> refreshSession({
    required String url,
    required String anonKey,
    required String refreshToken,
  }) async {
    _checkOnline();
    return SyncSession(
      accessToken: 'refreshed-token',
      refreshToken: refreshToken,
      userId: 'user-1',
      email: 'estudante@exemplo.com',
      expiresAtMs: DateTime.now().toUtc().millisecondsSinceEpoch + 3600000,
    );
  }

  @override
  Future<void> signOut({
    required String url,
    required String anonKey,
    required String accessToken,
  }) async {
    networkCalls++;
  }

  @override
  Future<void> pushChanges({
    required SyncConfig config,
    required SyncSession session,
    required SyncChangeBundle bundle,
  }) async {
    _checkOnline();
    void putAll(
      Map<String, Map<String, dynamic>> store,
      List<Map<String, dynamic>> rows,
      String Function(Map<String, dynamic>) keyOf,
    ) {
      for (final row in rows) {
        store[keyOf(row)] = {
          ...row,
          'server_updated_at': _tick(),
        };
      }
    }

    putAll(subjects, bundle.subjects, (r) => r['id'] as String);
    putAll(tags, bundle.tags, (r) => r['id'] as String);
    putAll(mediaAssets, bundle.mediaAssets, (r) => r['id'] as String);
    putAll(notes, bundle.notes, (r) => r['id'] as String);
    putAll(
      noteTags,
      bundle.noteTags,
      (r) => '${r['note_id']}:${r['tag_id']}',
    );
    putAll(noteBlocks, bundle.noteBlocks, (r) => r['id'] as String);
    putAll(drawingStrokes, bundle.drawingStrokes, (r) => r['id'] as String);
    putAll(
      noteMediaRefs,
      bundle.noteMediaRefs,
      (r) => '${r['note_id']}:${r['media_id']}',
    );
  }

  @override
  Future<SyncChangeBundle> pullChanges({
    required SyncConfig config,
    required SyncSession session,
    required int sinceCursorMs,
  }) async {
    _checkOnline();
    List<Map<String, dynamic>> filter(Map<String, Map<String, dynamic>> store) {
      return store.values
          .where((r) => (r['server_updated_at'] as int) > sinceCursorMs)
          .map((r) => Map<String, dynamic>.from(r))
          .toList();
    }

    final bundle = SyncChangeBundle(
      subjects: filter(subjects),
      tags: filter(tags),
      mediaAssets: filter(mediaAssets),
      notes: filter(notes),
      noteTags: filter(noteTags),
      noteBlocks: filter(noteBlocks),
      drawingStrokes: filter(drawingStrokes),
      noteMediaRefs: filter(noteMediaRefs),
      serverCursorMs: _serverClock,
    );
    return bundle;
  }

  @override
  Future<bool> mediaExists({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
  }) async {
    _checkOnline();
    return storage.containsKey(remoteKey);
  }

  @override
  Future<void> uploadMedia({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    _checkOnline();
    uploadCalls++;
    storage[remoteKey] = Uint8List.fromList(bytes);
  }

  @override
  Future<Uint8List> downloadMedia({
    required SyncConfig config,
    required SyncSession session,
    required String remoteKey,
  }) async {
    _checkOnline();
    final found = storage[remoteKey];
    if (found == null) {
      throw const SyncNetworkException('Mídia não encontrada na nuvem.');
    }
    return Uint8List.fromList(found);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  final pngBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGOQd1gFRAwQCgAa3gQl/EwwKwAAAABJRU5ErkJggg==',
  );

  group('Sincronização opcional offline-first e conflitos (Etapa 4B)', () {
    late Directory tempDir;
    late AppDatabase dbA;
    late AppDatabase dbB;
    late NoteImages imagesA;
    late NoteImages imagesB;
    late _FakeCloudGateway cloud;
    late SyncEngine engineA;
    late SyncEngine engineB;

    Future<void> connectBoth() async {
      await engineA.authenticate(
        supabaseUrl: 'https://demo.supabase.co',
        supabaseAnonKey: 'anon-key',
        email: 'estudante@exemplo.com',
        password: 'senha-segura',
      );
      await engineB.authenticate(
        supabaseUrl: 'https://demo.supabase.co',
        supabaseAnonKey: 'anon-key',
        email: 'estudante@exemplo.com',
        password: 'senha-segura',
      );
    }

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('study-4b-sync-');
      dbA = AppDatabase(NativeDatabase.memory());
      dbB = AppDatabase(NativeDatabase.memory());
      imagesA = NoteImages(dbA, directory: () async => Directory('${tempDir.path}/a'));
      imagesB = NoteImages(dbB, directory: () async => Directory('${tempDir.path}/b'));
      cloud = _FakeCloudGateway();
      engineA = SyncEngine(
        db: dbA,
        images: imagesA,
        gateway: cloud,
        sessionStore: InMemorySyncSessionStore(),
      );
      engineB = SyncEngine(
        db: dbB,
        images: imagesB,
        gateway: cloud,
        sessionStore: InMemorySyncSessionStore(),
      );
    });

    tearDown(() async {
      await dbA.close();
      await dbB.close();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('permanece 100% offline-first quando desativada (zero chamadas de rede)', () async {
      final subj = await dbA.subjectDao.createSubject(
        name: 'Matemática',
        colorHex: '#2563EB',
        iconKey: 'calculator',
      );
      await dbA.noteDao.createNote(subjectId: subj.id, title: 'Derivadas');

      final report = await engineA.sync();
      expect(report, isNull);
      expect(cloud.networkCalls, 0);
    });

    test('sincroniza matérias, notas, tags, desenhos e mídia deduplicada entre A e B', () async {
      await connectBoth();

      final subj = await dbA.subjectDao.createSubject(
        name: 'Física',
        colorHex: '#059669',
        iconKey: 'atom',
      );
      final noteId = await dbA.noteDao.createNote(
        subjectId: subj.id,
        title: 'Cinemática',
      );
      final tag = await dbA.tagAndSearchDao.createTag(
        name: 'Prova',
        colorHex: '#DC2626',
      );
      await dbA.tagAndSearchDao.setNoteTags(noteId: noteId, tagIds: {tag.id});

      final mediaId = await imagesA.import(pngBytes, 'grafico.png');
      final stroke = InkStroke('st1', 'pen', 0xff1d2535, 4, const [
        InkPoint(Offset(10, 10), 0.6, 0.1, 0.0),
        InkPoint(Offset(80, 50), 0.8, 0.2, 0.1),
      ]);
      final mapped = DocumentMapper.toBlockWriteModels(
        Document(
          root: Node(
            type: PageBlockKeys.type,
            children: [
              paragraphNode(text: 'Velocidade média e aceleração constante.'),
              Node(
                type: 'study_image',
                attributes: {'mediaId': mediaId, 'name': 'grafico.png'},
              ),
              Node(
                type: drawingNodeType,
                attributes: {'ink': [stroke.attributes]},
              ),
            ],
          ),
        ),
      );
      await dbA.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: mapped.blocks,
        previewText: mapped.previewText,
      );

      final repA = (await engineA.sync())!;
      expect(repA.uploadedMedia, 1);
      expect(cloud.uploadCalls, 1);

      // Dispositivo B importa o mesmo PNG antes do pull: mídia é reutilizada sem reupload.
      await imagesB.import(pngBytes, 'duplicado.png');
      final repB = (await engineB.sync())!;
      expect(repB.pulledRecords, greaterThan(0));
      expect(repB.reusedMedia, greaterThanOrEqualTo(1));
      expect(cloud.uploadCalls, 1);

      final notesB = await dbB.noteDao.watchNotes().first;
      expect(notesB.single.title, 'Cinemática');
      expect(notesB.single.tags.single.name, 'Prova');
      expect(notesB.single.hasDrawings, isTrue);
      expect(notesB.single.hasMedia, isTrue);

      final blocksB = await dbB.noteDao.getBlocksForNote(noteId);
      expect(blocksB.length, 3);
      final searchB = await dbB.tagAndSearchDao.searchNotes(query: 'aceleracao');
      expect(searchB.map((r) => r.noteId), contains(noteId));
    });

    test('mescla automaticamente alterações offline em blocos diferentes da mesma nota', () async {
      await connectBoth();

      final subj = await dbA.subjectDao.createSubject(
        name: 'História',
        colorHex: '#EA580C',
        iconKey: 'book',
      );
      final noteId = await dbA.noteDao.createNote(
        subjectId: subj.id,
        title: 'Revolução Industrial',
      );
      final initialBlocks = [
        NoteBlockWriteModel(
          id: 'blk-1',
          type: 'paragraph',
          orderKey: '00000001',
          contentJson: jsonEncode({
            'delta': [{'insert': 'Bloco 1 original'}],
          }),
          plainText: 'Bloco 1 original',
        ),
        NoteBlockWriteModel(
          id: 'blk-2',
          type: 'paragraph',
          orderKey: '00000002',
          contentJson: jsonEncode({
            'delta': [{'insert': 'Bloco 2 original'}],
          }),
          plainText: 'Bloco 2 original',
        ),
      ];
      await dbA.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: initialBlocks,
        previewText: 'Bloco 1 original',
      );

      await engineA.sync();
      await engineB.sync();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Dispositivo A edita somente blk-1 offline; Dispositivo B edita somente blk-2 offline.
      await dbA.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: [
          NoteBlockWriteModel(
            id: 'blk-1',
            type: 'paragraph',
            orderKey: '00000001',
            contentJson: jsonEncode({
              'delta': [{'insert': 'Bloco 1 editado no dispositivo A'}],
            }),
            plainText: 'Bloco 1 editado no dispositivo A',
          ),
          initialBlocks[1],
        ],
        previewText: 'Bloco 1 editado no dispositivo A',
      );
      await dbB.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: [
          initialBlocks[0],
          NoteBlockWriteModel(
            id: 'blk-2',
            type: 'paragraph',
            orderKey: '00000002',
            contentJson: jsonEncode({
              'delta': [{'insert': 'Bloco 2 editado no dispositivo B'}],
            }),
            plainText: 'Bloco 2 editado no dispositivo B',
          ),
        ],
        previewText: 'Bloco 2 editado no dispositivo B',
      );

      await engineA.sync();
      final repB = (await engineB.sync())!;
      expect(repB.conflicts, isEmpty);
      await engineA.sync();

      final mergedA = await dbA.noteDao.getBlocksForNote(noteId);
      final mergedB = await dbB.noteDao.getBlocksForNote(noteId);
      expect(
        mergedA.map((b) => b.plainText),
        ['Bloco 1 editado no dispositivo A', 'Bloco 2 editado no dispositivo B'],
      );
      expect(
        mergedB.map((b) => b.plainText),
        ['Bloco 1 editado no dispositivo A', 'Bloco 2 editado no dispositivo B'],
      );
    });

    test('preserva ambas as versões quando o mesmo bloco é editado simultaneamente', () async {
      await connectBoth();

      final subj = await dbA.subjectDao.createSubject(
        name: 'Química',
        colorHex: '#7C3AED',
        iconKey: 'flask',
      );
      final noteId = await dbA.noteDao.createNote(
        subjectId: subj.id,
        title: 'Ligações',
      );
      await dbA.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: [
          NoteBlockWriteModel(
            id: 'blk-shared',
            type: 'paragraph',
            orderKey: '00000001',
            contentJson: jsonEncode({
              'delta': [{'insert': 'Versão base'}],
            }),
            plainText: 'Versão base',
          ),
        ],
        previewText: 'Versão base',
      );
      await engineA.sync();
      await engineB.sync();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // Ambos editam o MESMO bloco offline com textos diferentes.
      await dbA.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: [
          NoteBlockWriteModel(
            id: 'blk-shared',
            type: 'paragraph',
            orderKey: '00000001',
            contentJson: jsonEncode({
              'delta': [{'insert': 'Ligação iônica — edição A'}],
            }),
            plainText: 'Ligação iônica — edição A',
          ),
        ],
        previewText: 'Ligação iônica — edição A',
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await dbB.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: [
          NoteBlockWriteModel(
            id: 'blk-shared',
            type: 'paragraph',
            orderKey: '00000001',
            contentJson: jsonEncode({
              'delta': [{'insert': 'Ligação covalente — edição B'}],
            }),
            plainText: 'Ligação covalente — edição B',
          ),
        ],
        previewText: 'Ligação covalente — edição B',
      );

      await engineA.sync();
      final repB = (await engineB.sync())!;
      expect(
        repB.conflicts.any((c) => c.kind == SyncConflictKind.sameBlockConcurrentEdit),
        isTrue,
      );

      final textsB = (await dbB.noteDao.getBlocksForNote(noteId))
          .map((b) => b.plainText)
          .toList();
      expect(textsB.length, 2);
      expect(textsB.any((t) => t.contains('Ligação covalente — edição B')), isTrue);
      expect(textsB.any((t) => t.contains('Ligação iônica — edição A')), isTrue);
    });

    test('mantém cópia recuperável em conflito de exclusão vs. edição simultânea', () async {
      await connectBoth();

      final subj = await dbA.subjectDao.createSubject(
        name: 'Biologia',
        colorHex: '#16A34A',
        iconKey: 'dna',
      );
      final noteId = await dbA.noteDao.createNote(
        subjectId: subj.id,
        title: 'Genética',
      );
      await engineA.sync();
      await engineB.sync();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      // A exclui para a lixeira e sincroniza; B edita offline e sincroniza depois.
      await dbA.noteDao.deleteNote(noteId);
      await engineA.sync();

      await dbB.noteDao.updateNoteTitle(noteId, 'Genética Mendeliana');
      final repB = (await engineB.sync())!;
      expect(
        repB.conflicts.any((c) => c.kind == SyncConflictKind.deleteVsEdit),
        isTrue,
      );

      final activeNotesB = await dbB.noteDao.watchNotes().first;
      expect(
        activeNotesB.any((n) => n.title.contains('Genética Mendeliana (cópia de conflito)')),
        isTrue,
      );
      final trashedB = await dbB.noteDao.watchTrashedNotes().first;
      expect(trashedB.any((n) => n.id == noteId), isTrue);
    });

    test('retoma sincronização automaticamente após falha de conexão sem perder fila', () async {
      await connectBoth();
      final subj = await dbA.subjectDao.createSubject(
        name: 'Geografia',
        colorHex: '#0284C7',
        iconKey: 'globe',
      );
      await dbA.noteDao.createNote(subjectId: subj.id, title: 'Climatologia');

      cloud.offline = true;
      await expectLater(engineA.sync(), throwsA(isA<SyncNetworkException>()));

      final pendingAfterFail = await (dbA.select(dbA.syncOutboxTable)
            ..orderBy([(t) => OrderingTerm.asc(t.seqId)]))
          .get();
      expect(pendingAfterFail, isNotEmpty);
      expect(pendingAfterFail.first.retryCount, 1);

      cloud.offline = false;
      final recovered = (await engineA.sync())!;
      expect(recovered.pushedRecords, greaterThan(0));
      expect(await dbA.select(dbA.syncOutboxTable).get(), isEmpty);
    });

    testWidgets('SyncSettingsCard inicia desativada e permite ativar e autenticar', (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            databaseProvider.overrideWithValue(dbA),
            syncGatewayProvider.overrideWithValue(cloud),
            syncSessionStoreProvider.overrideWithValue(InMemorySyncSessionStore()),
          ],
          child: const MaterialApp(
            home: Scaffold(body: SingleChildScrollView(child: SyncSettingsCard())),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Desativada (offline)'), findsOneWidget);

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      expect(find.text('URL do projeto Supabase'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'URL do projeto Supabase'),
        'https://demo.supabase.co',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Chave pública (Anon Key)'),
        'anon-key',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'E-mail'),
        'aluno@teste.com',
      );
      await tester.enterText(
        find.widgetWithText(TextField, 'Senha'),
        '123456',
      );

      await tester.ensureVisible(find.text('Entrar e sincronizar'));
      await tester.tap(find.text('Entrar e sincronizar'));
      await tester.pumpAndSettle();

      expect(find.text('aluno@teste.com'), findsOneWidget);
      expect(find.text('Sincronizado'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(milliseconds: 200));
    });
  });
}
