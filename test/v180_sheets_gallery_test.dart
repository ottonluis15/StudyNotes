import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:study_notes/app/di/providers.dart';
import 'package:study_notes/data/local/database.dart';
import 'package:study_notes/features/editor/application/document_mapper.dart';
import 'package:study_notes/features/editor/application/note_images.dart';
import 'package:study_notes/features/editor/domain/ink_stroke.dart';
import 'package:study_notes/features/editor/domain/note_page_config.dart';
import 'package:study_notes/features/editor/presentation/canvas/note_sheets_gallery.dart';
import 'package:study_notes/features/notes/domain/note_entity.dart';
import 'package:study_notes/features/notes/presentation/note_sheet_thumbnail.dart';
import 'package:study_notes/features/notes/presentation/notes_providers.dart';
import 'package:study_notes/features/notes/presentation/subject_notes_hub.dart';
import 'package:study_notes/features/settings/presentation/app_update_card.dart';
import 'package:study_notes/features/subjects/domain/subject_entity.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => initializeDateFormatting('pt_BR'));

  group('v1.8.0 — NotePageConfig.bookmarked e helpers de atualização', () {
    test('NotePageConfig serializa e desserializa bookmarked', () {
      const normal = NotePageConfig();
      expect(normal.bookmarked, isFalse);
      expect(normal.toJson().containsKey('bookmarked'), isFalse);

      final marked = normal.copyWith(bookmarked: true);
      final json = marked.toJson();
      expect(json['bookmarked'], isTrue);
      final restored = NotePageConfig.fromJson(json);
      expect(restored.bookmarked, isTrue);
      expect(restored, equals(marked));
    });

    test('compareSemver e pickReleaseDownloadUrl escolhem o artefato certo', () {
      expect(compareSemver('v1.8.0', '1.7.2+11'), greaterThan(0));
      expect(compareSemver('1.8.0+12', 'v1.8.0'), 0);
      expect(compareSemver('1.7.2', 'v1.8.0'), lessThan(0));

      final release = {
        'html_url':
            'https://github.com/ottonluis15/StudyNotes/releases/tag/v1.8.0',
        'assets': [
          {
            'name': 'CadernoDeEstudos-v1.8.0-android-arm64.apk',
            'browser_download_url': 'https://example.com/arm64.apk',
          },
          {
            'name': 'CadernoDeEstudos-v1.8.0-android-universal.apk',
            'browser_download_url': 'https://example.com/universal.apk',
          },
          {
            'name': 'CadernoDeEstudos-Setup-1.8.0.exe',
            'browser_download_url': 'https://example.com/setup.exe',
          },
        ],
      };

      expect(
        pickReleaseDownloadUrl(release, isAndroid: true, isWindows: false),
        'https://example.com/universal.apk',
      );
      expect(
        pickReleaseDownloadUrl(release, isAndroid: false, isWindows: true),
        'https://example.com/setup.exe',
      );
      expect(
        pickReleaseDownloadUrl(release, isAndroid: false, isWindows: false),
        'https://github.com/ottonluis15/StudyNotes/releases/tag/v1.8.0',
      );
    });
  });

  group('v1.8.0 — Galeria visual de folhas (Desktop e Mobile)', () {
    late AppDatabase db;

    setUp(() {
      db = AppDatabase(NativeDatabase.memory());
    });

    tearDown(() async {
      await db.close();
    });

    List<SheetPreviewData> sampleSheets() => [
          const SheetPreviewData(
            index: 0,
            pageConfig: NotePageConfig(),
            title: 'Cálculo I',
            excerptLines: ['Limites e continuidade'],
            searchableText: 'Cálculo I\nLimites e continuidade',
          ),
          const SheetPreviewData(
            index: 1,
            pageConfig: NotePageConfig(paper: DrawingPaperStyle.lined),
            excerptLines: ['Derivadas parciais'],
            searchableText: 'Derivadas parciais e regra da cadeia',
          ),
          const SheetPreviewData(
            index: 2,
            pageConfig: NotePageConfig(paper: DrawingPaperStyle.grid),
            excerptLines: ['Integrais duplas'],
            searchableText: 'Integrais duplas em coordenadas polares',
          ),
        ];

    testWidgets(
      'Mobile (360×740): abas Sumário/Folhas/Marcadas, busca, favorito e salto sem overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 740);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        int? picked;
        final toggled = <int, bool>{};

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: FilledButton(
                    onPressed: () async {
                      picked = await showNoteSheetsGallery(
                        ctx,
                        sheets: sampleSheets(),
                        currentIndex: 0,
                        images: NoteImages(db),
                        noteTitle: 'Cálculo I',
                        onToggleBookmark: (idx, val) => toggled[idx] = val,
                      );
                    },
                    child: const Text('Abrir galeria'),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('Abrir galeria'));
        await tester.pumpAndSettle();

        expect(find.text('Sumário'), findsOneWidget);
        expect(find.text('Folhas'), findsOneWidget);
        expect(find.text('(0)'), findsOneWidget);
        expect(find.text('Folha 1'), findsOneWidget);
        expect(find.text('Folha 2'), findsOneWidget);
        expect(find.text('Folha 3'), findsOneWidget);
        expect(tester.takeException(), isNull);

        // Marca Folha 2 como favorita e confere atualização imediata da aba de marcadas (1)
        await tester.tap(find.byKey(const ValueKey('sheet-gallery-bookmark-1')));
        await tester.pumpAndSettle();
        expect(toggled[1], isTrue);
        expect(find.text('(1)'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('sheet-gallery-tab-bookmarks')));
        await tester.pumpAndSettle();
        expect(find.text('Folha 2'), findsOneWidget);
        expect(find.text('Folha 1'), findsNothing);

        // Alterna para Sumário e filtra sem acento
        await tester.tap(find.text('Sumário'));
        await tester.pumpAndSettle();
        await tester.enterText(
          find.byKey(const ValueKey('sheet-gallery-search')),
          'polares',
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('sheet-gallery-summary-2')),
          findsOneWidget,
        );

        await tester.tap(find.byKey(const ValueKey('sheet-gallery-summary-2')));
        await tester.pumpAndSettle();
        expect(picked, 2);
        expect(tester.takeException(), isNull);
      },
    );
  });

  group('v1.8.0 — Galeria de folhas na Central da Matéria', () {
    late AppDatabase widgetDb;
    late SubjectEntity subjectEntity;
    late String noteId;

    setUp(() async {
      widgetDb = AppDatabase(NativeDatabase.memory());
      final subj = await widgetDb.subjectDao.createSubject(
        name: 'Física',
        colorHex: '#2563EB',
        iconKey: 'atom',
      );
      noteId = await widgetDb.noteDao.createNote(
        subjectId: subj.id,
        title: 'Óptica Geométrica',
      );
      final doc1 = Document.blank()
        ..insert([0], [paragraphNode(text: 'Reflexão da luz')]);
      final doc2 = Document.blank()
        ..insert([0], [paragraphNode(text: 'Lei de Snell')]);

      final mapped = DocumentMapper.toBlockWriteModels(
        doc1,
        canvas: NoteCanvasDocumentState(
          configBlockId: 'cfg-1',
          inkBlockId: 'ink-1',
          pageConfig: const NotePageConfig(),
          extraPages: [
            NotePageSheet(
              id: 'sheet-2',
              inkBlockId: 'ink-2',
              pageConfig: const NotePageConfig(paper: DrawingPaperStyle.lined),
              documentJson: doc2.toJson(),
            ),
          ],
        ),
      );
      await widgetDb.noteDao.saveNoteBlocks(
        noteId: noteId,
        blocks: mapped.blocks,
        previewText: mapped.previewText,
      );
      subjectEntity = (await widgetDb.subjectDao.watchSubjects().first).single;
    });

    tearDown(() async {
      await widgetDb.close();
    });

    testWidgets(
      'SubjectNotesHub abre galeria de todas as folhas da nota e solicita a folha escolhida',
      (tester) async {
        tester.view.physicalSize = const Size(980, 720);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        NoteEntity? openedNote;
        ({String noteId, int pageIndex})? requested;

        await tester.pumpWidget(
          ProviderScope(
            overrides: [databaseProvider.overrideWithValue(widgetDb)],
            child: MaterialApp(
              home: Scaffold(
                body: Consumer(
                  builder: (ctx, ref, _) {
                    final notesAsync =
                        ref.watch(notesBySubjectProvider(subjectEntity.id));
                    requested = ref.watch(requestedNotePageIndexProvider);
                    return SubjectNotesHub(
                      subject: subjectEntity,
                      notesAsync: notesAsync,
                      onRetry: () {},
                      onOpenNote: (n) => openedNote = n,
                      onCreateNote: () {},
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        // Toca no indicador "2 folhas" do card para abrir a galeria
        final sheetsBtn = find.byTooltip('Ver todas as folhas');
        expect(sheetsBtn, findsOneWidget);
        await tester.tap(sheetsBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Folha 1'), findsOneWidget);
        expect(find.text('Folha 2'), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('sheet-gallery-tile-1')));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(openedNote?.id, noteId);
        expect(requested, equals((noteId: noteId, pageIndex: 1)));

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump(const Duration(milliseconds: 50));
      },
    );
  });
}
