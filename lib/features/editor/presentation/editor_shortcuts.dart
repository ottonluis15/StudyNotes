import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'blocks/code_block_component.dart';

/// Converte o(s) bloco(s) da seleção atual para [targetType] preservando texto
/// e filhos. Quando todos os blocos selecionados já estão no tipo alvo, reverte
/// para parágrafo (exceto quando o alvo já é parágrafo).
Future<void> toggleBlockType(
  EditorState editorState,
  String targetType, {
  Attributes extra = const {},
}) async {
  final selection = editorState.selection;
  final List<Node> targetNodes;
  if (selection == null) {
    final first = editorState.getNodeAtPath([0]);
    if (first == null || first.delta == null) return;
    targetNodes = [first];
  } else {
    targetNodes = editorState
        .getNodesInSelection(selection)
        .where((node) => node.delta != null)
        .toList();
    if (targetNodes.isEmpty) return;
  }

  final targetLevel = extra[HeadingBlockKeys.level];
  final alreadyActive = targetType != ParagraphBlockKeys.type &&
      targetNodes.every(
        (node) =>
            node.type == targetType &&
            (targetLevel == null ||
                node.attributes[HeadingBlockKeys.level] == targetLevel),
      );

  final nextType = alreadyActive ? ParagraphBlockKeys.type : targetType;
  final nextExtra = alreadyActive ? const <String, dynamic>{} : extra;

  final tx = editorState.transaction;
  for (final node in targetNodes) {
    final canKeepChildren = nextType != HeadingBlockKeys.type;
    final replacement = Node(
      id: node.id,
      type: nextType,
      attributes: <String, dynamic>{
        'delta': (node.delta ?? Delta()).toJson(),
        ...nextExtra,
      },
      children: canKeepChildren ? node.children : const [],
    );
    if (!canKeepChildren && node.children.isNotEmpty) {
      tx.insertNodes(node.path, [replacement, ...node.children]);
    } else {
      tx.insertNode(node.path, replacement);
    }
    tx.deleteNode(node);
  }
  tx.afterSelection =
      selection ?? Selection.collapsed(Position(path: targetNodes.first.path));
  await editorState.apply(tx);
}

/// Insere um bloco de código editável após o bloco atual (sempre no nível raiz
/// do documento, mesmo se o cursor estiver dentro de uma lista) e garante um
/// parágrafo abaixo para continuar digitando.
Future<void> insertCodeBlock(
  EditorState editorState, {
  String language = 'dart',
  String initialCode = '',
}) async {
  final root = editorState.document.root;
  final selPath = editorState.selection?.end.path;
  final index = selPath == null || selPath.isEmpty
      ? root.children.length
      : (selPath.first + 1).clamp(0, root.children.length);
  final codeNode = Node(
    type: CodeBlockKeys.type,
    attributes: {
      CodeBlockKeys.code: initialCode,
      CodeBlockKeys.language: language,
      CodeBlockKeys.autoFocus: true,
    },
  );
  final needsTrailingParagraph =
      index == root.children.length || root.children[index].delta == null;
  final tx = editorState.transaction
    ..insertNodes(
      [index],
      [
        codeNode,
        if (needsTrailingParagraph) paragraphNode(),
      ],
    );
  // Libera a seleção do AppFlowyEditor para o TextField do bloco de código
  // assumir o teclado nativo sem conflito no Android/iOS.
  tx.afterSelection = null;
  await editorState.apply(tx);
}

/// Insere uma linha divisória seguida de um parágrafo e move o cursor para ele.
Future<void> insertDividerBlock(EditorState editorState) async {
  final root = editorState.document.root;
  final basePath = editorState.selection?.end.path ??
      [root.children.isEmpty ? 0 : root.children.length - 1];
  final insertPath = root.children.isEmpty ? [0] : basePath.next;
  final tx = editorState.transaction
    ..insertNode(insertPath, dividerNode())
    ..insertNode(insertPath.next, paragraphNode())
    ..afterSelection = Selection.collapsed(Position(path: insertPath.next));
  await editorState.apply(tx);
}

/// Atalho Markdown `> ` para criar bloco de citação.
final CharacterShortcutEvent formatGreaterThanToQuote = CharacterShortcutEvent(
  key: 'study-markdown-quote',
  character: ' ',
  handler: (editorState) async => formatMarkdownSymbol(
    editorState,
    (node) => node.type != QuoteBlockKeys.type,
    (_, text, __) => text == '>',
    (_, node, delta) => [
      quoteNode(
        attributes: {
          QuoteBlockKeys.delta: delta.compose(Delta()..delete(1)).toJson(),
        },
      ),
      if (node.children.isNotEmpty) ...node.children,
    ],
  ),
);

/// Atalho Markdown `` ``` `` (ou `` ```dart ``) + Espaço para bloco de código.
final CharacterShortcutEvent formatBackticksToCodeOnSpace =
    CharacterShortcutEvent(
  key: 'study-markdown-code-space',
  character: ' ',
  handler: _convertFencedBackticksToCode,
);

/// Atalho Markdown `` ``` `` (ou `` ```python ``) + Enter para bloco de código.
final CharacterShortcutEvent formatBackticksToCodeOnEnter =
    CharacterShortcutEvent(
  key: 'study-markdown-code-enter',
  character: '\n',
  handler: _convertFencedBackticksToCode,
);

Future<bool> _convertFencedBackticksToCode(EditorState editorState) async {
  final selection = editorState.selection;
  if (selection == null || !selection.isCollapsed) return false;

  final node = editorState.getNodeAtPath(selection.end.path);
  final delta = node?.delta;
  if (node == null || node.type != ParagraphBlockKeys.type || delta == null) {
    return false;
  }

  final fullText = delta.toPlainText();
  final prefix = fullText.substring(0, selection.end.offset);
  final match = RegExp(r'^```([a-zA-Z0-9_]*)$').firstMatch(prefix);
  if (match == null) return false;

  final language = _resolveCodeLanguage(match.group(1) ?? '');
  final trailingCode = fullText.substring(selection.end.offset).trimLeft();
  final codeNode = Node(
    type: CodeBlockKeys.type,
    attributes: {
      CodeBlockKeys.code: trailingCode,
      CodeBlockKeys.language: language,
    },
  );

  final tx = editorState.transaction
    ..insertNodes(node.path, [codeNode, paragraphNode()])
    ..deleteNode(node)
    ..afterSelection = Selection.collapsed(Position(path: node.path.next));
  await editorState.apply(tx);
  return true;
}

String _resolveCodeLanguage(String raw) {
  final normalized = raw.trim().toLowerCase();
  const aliases = <String, String>{
    'js': 'javascript',
    'ts': 'typescript',
    'py': 'python',
    'sh': 'bash',
    'shell': 'bash',
    'txt': 'texto',
    'text': 'texto',
  };
  final candidate = aliases[normalized] ?? normalized;
  if (CodeBlockKeys.supportedLanguages.contains(candidate)) {
    return candidate;
  }
  return 'texto';
}

/// Conjunto completo de atalhos por caracteres (Markdown) do editor.
final List<CharacterShortcutEvent> studyEditorCharacterShortcuts = [
  formatGreaterThanToQuote,
  formatBackticksToCodeOnSpace,
  formatBackticksToCodeOnEnter,
  ...standardCharacterShortcutEvents,
];

CommandShortcutEvent _blockCommand({
  required String key,
  required String description,
  required String command,
  required String macOSCommand,
  required Future<void> Function(EditorState) action,
}) {
  return CommandShortcutEvent(
    key: key,
    getDescription: () => description,
    command: command,
    macOSCommand: macOSCommand,
    handler: (editorState) {
      if (editorState.selection == null) return KeyEventResult.ignored;
      unawaited(action(editorState));
      return KeyEventResult.handled;
    },
  );
}

/// Combina os atalhos de bloco do study_notes com os atalhos padrão/mídia.
List<CommandShortcutEvent> studyEditorCommandShortcuts(
  List<CommandShortcutEvent> baseShortcuts,
) {
  return [
    _blockCommand(
      key: 'study-heading-1',
      description: 'Alternar Título 1',
      command: 'ctrl+alt+1',
      macOSCommand: 'cmd+alt+1',
      action: (s) => toggleBlockType(
        s,
        HeadingBlockKeys.type,
        extra: {HeadingBlockKeys.level: 1},
      ),
    ),
    _blockCommand(
      key: 'study-heading-2',
      description: 'Alternar Título 2',
      command: 'ctrl+alt+2',
      macOSCommand: 'cmd+alt+2',
      action: (s) => toggleBlockType(
        s,
        HeadingBlockKeys.type,
        extra: {HeadingBlockKeys.level: 2},
      ),
    ),
    _blockCommand(
      key: 'study-heading-3',
      description: 'Alternar Título 3',
      command: 'ctrl+alt+3',
      macOSCommand: 'cmd+alt+3',
      action: (s) => toggleBlockType(
        s,
        HeadingBlockKeys.type,
        extra: {HeadingBlockKeys.level: 3},
      ),
    ),
    _blockCommand(
      key: 'study-paragraph',
      description: 'Converter em parágrafo',
      command: 'ctrl+alt+0',
      macOSCommand: 'cmd+alt+0',
      action: (s) => toggleBlockType(s, ParagraphBlockKeys.type),
    ),
    _blockCommand(
      key: 'study-numbered-list',
      description: 'Alternar lista numerada',
      command: 'ctrl+shift+7',
      macOSCommand: 'cmd+shift+7',
      action: (s) => toggleBlockType(s, NumberedListBlockKeys.type),
    ),
    _blockCommand(
      key: 'study-bulleted-list',
      description: 'Alternar lista com marcadores',
      command: 'ctrl+shift+8',
      macOSCommand: 'cmd+shift+8',
      action: (s) => toggleBlockType(s, BulletedListBlockKeys.type),
    ),
    _blockCommand(
      key: 'study-checklist',
      description: 'Alternar checklist',
      command: 'ctrl+shift+9',
      macOSCommand: 'cmd+shift+9',
      action: (s) => toggleBlockType(
        s,
        TodoListBlockKeys.type,
        extra: {TodoListBlockKeys.checked: false},
      ),
    ),
    _blockCommand(
      key: 'study-quote',
      description: 'Alternar citação',
      command: 'ctrl+shift+q',
      macOSCommand: 'cmd+shift+q',
      action: (s) => toggleBlockType(s, QuoteBlockKeys.type),
    ),
    _blockCommand(
      key: 'study-code-block',
      description: 'Inserir bloco de código',
      command: 'ctrl+alt+c',
      macOSCommand: 'cmd+alt+c',
      action: insertCodeBlock,
    ),
    _blockCommand(
      key: 'study-divider',
      description: 'Inserir divisor',
      command: 'ctrl+shift+h',
      macOSCommand: 'cmd+shift+h',
      action: insertDividerBlock,
    ),
    ...baseShortcuts,
  ];
}

bool _shortcutsDialogOpen = false;

/// Exibe referência completa de todos os atalhos de teclado e Markdown do app
/// (acionada globalmente com `Ctrl/Cmd + ;`).
Future<void> showEditorShortcutsDialog(BuildContext context) async {
  if (_shortcutsDialogOpen) return;
  _shortcutsDialogOpen = true;
  const rows = [
    ('Mostrar todos os atalhos (global)', 'Ctrl/Cmd + ;'),
    ('Busca rápida (Command Palette)', 'Ctrl/Cmd + K'),
    ('Nova nota / Alternar modo foco', 'Ctrl/Cmd + N · Ctrl/Cmd + \\'),
    ('Nova folha na nota', 'Ctrl/Cmd + Alt + N'),
    ('Folha anterior / Próxima folha', 'Alt + PageUp / PageDown'),
    ('Modos Texto / Caneta / Mover', 'Alt + 1 / 2 / 3'),
    ('Aumentar / Diminuir zoom', 'Ctrl/Cmd + + / - · Ctrl + Scroll'),
    ('Ajustar folha / Centralizar', 'Ctrl/Cmd + 0 · Alt + C'),
    ('Papel e cor de fundo', 'Ctrl/Cmd + Shift + P'),
    ('Pincéis (Caneta / Tinteiro / Lápis / Marca)', 'P / T / L / M'),
    ('Balde / Borracha / Selecionar / Régua', 'G / E / S / R'),
    ('Espessura do pincel (- / +)', '[ / ]'),
    ('Duplicar traços selecionados', 'Ctrl/Cmd + D'),
    ('Mover / Girar imagem selecionada', 'Setas · Q / E (ou [ / ])'),
    ('Negrito / Itálico / Sublinhado / Código', 'Ctrl/Cmd + B / I / U / E'),
    ('Desfazer / Refazer', 'Ctrl/Cmd + Z / Y'),
    ('Títulos H1 / H2 / H3 · Parágrafo', 'Ctrl/Cmd + Alt + 1 / 2 / 3 / 0'),
    ('Lista numerada / marcadores / checklist', 'Ctrl/Cmd + Shift + 7 / 8 / 9'),
    ('Citação / Bloco de código / Divisor', 'Ctrl+Shift+Q · Ctrl+Alt+C · Ctrl+Shift+H'),
    ('Markdown rápido', '# · - · 1. · [] · > · ```'),
  ];

  try {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(LucideIcons.keyboard, size: 20),
            SizedBox(width: 8),
            Expanded(child: Text('Todos os atalhos (Ctrl + ;)')),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: ListView.separated(
            shrinkWrap: true,
            itemCount: rows.length,
            separatorBuilder: (_, __) => const Divider(height: 12),
            itemBuilder: (context, i) {
              final (label, keys) = rows[i];
              final theme = Theme.of(context);
              return Row(
                children: [
                  Expanded(
                    child: Text(label, style: theme.textTheme.bodyMedium),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      keys,
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontFamily: 'monospace',
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Fechar'),
          ),
        ],
      ),
    );
  } finally {
    _shortcutsDialogOpen = false;
  }
}
