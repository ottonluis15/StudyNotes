import 'dart:convert';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:uuid/uuid.dart';

import '../../../core/utils/fractional_index.dart';
import '../../../data/local/daos/note_dao.dart';
import '../../../data/local/database.dart';
import '../domain/ink_stroke.dart';
import '../domain/note_page_config.dart';
import '../presentation/blocks/code_block_component.dart';
import 'video_link.dart';

/// Resultado da serialização de um [Document] do AppFlowy Editor para blocos SQLite.
class MappedDocumentBlocks {
  const MappedDocumentBlocks({
    required this.blocks,
    required this.previewText,
  });

  final List<NoteBlockWriteModel> blocks;
  final String previewText;
}

/// Converte bidirecionalmente a árvore de [Node] do AppFlowy Editor e as camadas
/// da folha unificada (`page_config`, `canvas_image`, `page_ink`) para `note_blocks`.
abstract final class DocumentMapper {
  static const Uuid _uuid = Uuid();

  static bool isCanvasMetaType(String type) =>
      type == pageConfigBlockType ||
      type == canvasImageBlockType ||
      type == pageInkBlockType;

  /// Extrai a configuração de papel, as imagens livres e a camada de tinta
  /// unificada a partir das linhas carregadas de `note_blocks`.
  static NoteCanvasDocumentState extractCanvasState(List<NoteBlockRow> rows) {
    String? configId;
    var pageConfig = const NotePageConfig();
    String? inkId;
    final strokes = <InkStroke>[];
    final images = <FloatingImageItem>[];

    for (final row in rows) {
      if (row.type == pageConfigBlockType) {
        configId = row.id;
        pageConfig = NotePageConfig.fromJson(_safeDecodeMap(row.contentJson));
      } else if (row.type == canvasImageBlockType) {
        final item = FloatingImageItem.fromBlock(
          row.id,
          _safeDecodeMap(row.contentJson),
        );
        if (item != null) images.add(item);
      } else if (row.type == pageInkBlockType) {
        inkId = row.id;
        final decoded = _safeDecodeMap(row.contentJson);
        for (final raw in decoded['ink'] as List? ?? const []) {
          if (raw is Map) {
            try {
              strokes.add(InkStroke.read(raw));
            } catch (_) {}
          }
        }
      }
    }

    images.sort((a, b) => a.zIndex.compareTo(b.zIndex));

    return NoteCanvasDocumentState(
      configBlockId: configId ?? _uuid.v7(),
      inkBlockId: inkId ?? _uuid.v7(),
      pageConfig: pageConfig,
      floatingImages: List.unmodifiable(images),
      pageStrokes: List.unmodifiable(strokes),
    );
  }

  /// Reconstrói um [Document] editável (blocos de fluxo) a partir das linhas do SQLite.
  static Document fromBlockRows(List<NoteBlockRow> rows) {
    final flowRows = rows.where((r) => !isCanvasMetaType(r.type)).toList();
    if (flowRows.isEmpty) {
      return Document.blank(withInitialText: true);
    }

    final childrenByParent = <String?, List<NoteBlockRow>>{};
    for (final row in flowRows) {
      childrenByParent.putIfAbsent(row.parentBlockId, () => []).add(row);
    }

    List<Node> buildChildren(String? parentId) {
      final list = childrenByParent[parentId] ?? const [];
      return list.map((row) {
        final content = _safeDecodeMap(row.contentJson);
        final nodeType = _storageTypeToEditorType(row.type);
        final attributes = _storageContentToAttributes(row.type, content);
        return Node(
          id: row.id,
          type: nodeType,
          attributes: attributes,
          children: buildChildren(row.id),
        );
      }).toList();
    }

    final rootChildren = buildChildren(null);
    if (rootChildren.isEmpty) {
      return Document.blank(withInitialText: true);
    }

    return Document(
      root: Node(
        type: PageBlockKeys.type,
        children: rootChildren,
      ),
    );
  }

  /// Achata a árvore do [Document] (e opcionalmente as camadas da folha unificada)
  /// em [NoteBlockWriteModel] preservando IDs, ordem, referências de mídia e FTS5.
  static MappedDocumentBlocks toBlockWriteModels(
    Document document, {
    NoteCanvasDocumentState? canvas,
  }) {
    final blocks = <NoteBlockWriteModel>[];
    final previewParts = <String>[];

    void walk(Iterable<Node> nodes, String? parentId) {
      final list = nodes.toList();
      final orderKeys = FractionalIndex.generateSequence(list.length);

      for (var i = 0; i < list.length; i++) {
        final node = list[i];
        final blockId = node.id.isNotEmpty ? node.id : _uuid.v7();
        final storageType = _editorNodeToStorageType(node);
        final contentMap = _editorNodeToStorageContent(node);
        final plainText = _extractPlainText(node);

        if (plainText.isNotEmpty && previewParts.length < 4) {
          previewParts.add(plainText);
        }

        blocks.add(
          NoteBlockWriteModel(
            id: blockId,
            parentBlockId: parentId,
            mediaId: node.type == 'study_image'
                ? node.attributes['mediaId'] as String?
                : null,
            strokes: node.type == drawingNodeType
                ? (node.attributes['ink'] as List? ?? const [])
                : const [],
            type: storageType,
            orderKey: orderKeys[i],
            contentJson: jsonEncode(contentMap),
            plainText: plainText,
          ),
        );

        if (node.children.isNotEmpty) {
          walk(node.children, blockId);
        }
      }
    }

    walk(document.root.children, null);

    if (canvas != null) {
      // 1. Configuração da folha (cor de fundo, pauta, espaçamento, altura)
      blocks.add(
        NoteBlockWriteModel(
          id: canvas.configBlockId,
          type: pageConfigBlockType,
          orderKey: '~00_page_config',
          contentJson: jsonEncode(canvas.pageConfig.toJson()),
          plainText: '',
        ),
      );

      // 2. Imagens livres sobre a folha (mantém mediaId para deduplicação, backup e sync)
      for (var i = 0; i < canvas.floatingImages.length; i++) {
        final img = canvas.floatingImages[i];
        final searchable =
            img.caption.isEmpty ? img.name : '${img.name} ${img.caption}';
        blocks.add(
          NoteBlockWriteModel(
            id: img.id,
            mediaId: img.mediaId,
            type: canvasImageBlockType,
            orderKey: '~01_img_${i.toString().padLeft(4, '0')}',
            contentJson: jsonEncode(img.toJson()),
            plainText: searchable,
          ),
        );
      }

      // 3. Camada de tinta unificada (traços gravados em `drawing_strokes`)
      if (canvas.pageStrokes.isNotEmpty) {
        blocks.add(
          NoteBlockWriteModel(
            id: canvas.inkBlockId,
            type: pageInkBlockType,
            orderKey: '~02_page_ink',
            contentJson: jsonEncode({
              'canvasWidth': kUnifiedPageWidth,
              'canvasHeight': canvas.pageConfig.pageHeight,
              'strokeCount': canvas.pageStrokes.length,
            }),
            plainText: '',
            strokes: [for (final s in canvas.pageStrokes) s.attributes],
          ),
        );
      }
    }

    final combinedPreview = previewParts.join(' · ');
    final trimmedPreview = combinedPreview.length > 180
        ? '${combinedPreview.substring(0, 180)}…'
        : combinedPreview;

    return MappedDocumentBlocks(
      blocks: blocks,
      previewText: trimmedPreview,
    );
  }

  static String _editorNodeToStorageType(Node node) {
    if (node.type == drawingNodeType) return 'drawing';
    if (node.type == 'study_image') return 'image';
    if (node.type == 'study_video') return 'video';
    if (node.type == HeadingBlockKeys.type) {
      final level =
          (node.attributes[HeadingBlockKeys.level] as num?)?.toInt() ?? 1;
      return switch (level) {
        1 => 'heading_1',
        2 => 'heading_2',
        _ => 'heading_3',
      };
    }
    if (node.type == BulletedListBlockKeys.type) return 'bullet_list';
    if (node.type == NumberedListBlockKeys.type) return 'numbered_list';
    if (node.type == TodoListBlockKeys.type) return 'checklist';
    if (node.type == QuoteBlockKeys.type) return 'quote';
    if (node.type == DividerBlockKeys.type) return 'divider';
    if (node.type == CodeBlockKeys.type) return 'code';
    return 'paragraph';
  }

  static String _storageTypeToEditorType(String storageType) {
    return switch (storageType) {
      'drawing' => drawingNodeType,
      'image' => 'study_image',
      'video' => 'study_video',
      'heading_1' || 'heading_2' || 'heading_3' => HeadingBlockKeys.type,
      'bullet_list' => BulletedListBlockKeys.type,
      'numbered_list' => NumberedListBlockKeys.type,
      'checklist' => TodoListBlockKeys.type,
      'quote' => QuoteBlockKeys.type,
      'divider' => DividerBlockKeys.type,
      'code' => CodeBlockKeys.type,
      _ => ParagraphBlockKeys.type,
    };
  }

  static Attributes _editorNodeToStorageContent(Node node) {
    final map = Attributes.from(node.attributes);
    if (node.type == drawingNodeType) map.remove('ink');
    if (node.delta != null) {
      map['delta'] = node.delta!.toJson();
    }
    return map;
  }

  static Attributes _storageContentToAttributes(
    String storageType,
    Attributes content,
  ) {
    final attrs = Attributes.from(content);
    if (storageType == 'heading_1') {
      attrs[HeadingBlockKeys.level] = 1;
    } else if (storageType == 'heading_2') {
      attrs[HeadingBlockKeys.level] = 2;
    } else if (storageType == 'heading_3') {
      attrs[HeadingBlockKeys.level] = 3;
    } else if (storageType == 'checklist') {
      attrs[TodoListBlockKeys.checked] =
          attrs[TodoListBlockKeys.checked] == true;
    }
    return attrs;
  }

  static String _extractPlainText(Node node) {
    if (node.type == 'study_image') {
      final name = (node.attributes['name'] as String? ?? 'Imagem').trim();
      final caption = (node.attributes['caption'] as String? ?? '').trim();
      return caption.isEmpty ? name : '$name $caption';
    }
    if (node.type == 'study_video') {
      final url = (node.attributes['url'] as String? ?? 'Vídeo').trim();
      final bookmarks =
          VideoBookmark.listFromJson(node.attributes['bookmarks']);
      if (bookmarks.isEmpty) return url;
      final notes =
          bookmarks.map((b) => '${b.formattedTime} ${b.label}').join(' ');
      return '$url $notes';
    }
    if (node.type == CodeBlockKeys.type) {
      return (node.attributes[CodeBlockKeys.code] as String? ?? '').trim();
    }
    return (node.delta?.toPlainText() ?? '').trim();
  }

  static Attributes _safeDecodeMap(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return Attributes.from(decoded);
      }
    } catch (_) {}
    return <String, dynamic>{'delta': <Object>[]};
  }
}
