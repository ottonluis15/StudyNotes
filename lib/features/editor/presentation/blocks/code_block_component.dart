import 'dart:async';

import 'package:appflowy_editor/appflowy_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Chaves do bloco de código personalizado no documento.
abstract final class CodeBlockKeys {
  static const String type = 'code';
  static const String code = 'code';
  static const String language = 'language';
  static const String autoFocus = '_autoFocus';

  static const List<String> supportedLanguages = [
    'texto', 'dart', 'python', 'javascript', 'typescript',
    'sql', 'java', 'c', 'html', 'css', 'bash',
  ];
}

/// Construtor de bloco de código editável integrado ao AppFlowyEditor.
class CodeBlockComponentBuilder extends BlockComponentBuilder {
  CodeBlockComponentBuilder({
    required this.editorState,
    super.configuration = const BlockComponentConfiguration(),
    this.lineSpacing,
  }) {
    validate = (node) => node.type == CodeBlockKeys.type;
  }

  final EditorState editorState;
  final double? lineSpacing;

  @override
  BlockComponentWidget build(BlockComponentContext blockComponentContext) {
    final node = blockComponentContext.node;
    return CodeBlockComponentWidget(
      key: node.key,
      node: node,
      configuration: configuration,
      editorState: editorState,
      lineSpacing: lineSpacing,
    );
  }
}

class CodeBlockComponentWidget extends BlockComponentStatefulWidget {
  const CodeBlockComponentWidget({
    super.key,
    required super.node,
    required super.configuration,
    required this.editorState,
    this.lineSpacing,
  });

  final EditorState editorState;
  final double? lineSpacing;

  @override
  State<CodeBlockComponentWidget> createState() => _CodeBlockComponentWidgetState();
}

class _CodeBlockComponentWidgetState extends State<CodeBlockComponentWidget> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();
  late String _language;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(
      text: widget.node.attributes[CodeBlockKeys.code] as String? ?? '',
    );
    _language = widget.node.attributes[CodeBlockKeys.language] as String? ?? 'texto';
    _focusNode.addListener(_onFocusChanged);
    if (widget.node.attributes[CodeBlockKeys.autoFocus] == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        widget.editorState.selection = null;
        _focusNode.requestFocus();
        unawaited(
          Scrollable.ensureVisible(
            context,
            duration: const Duration(milliseconds: 220),
            alignment: 0.35,
          ),
        );
      });
    }
  }

  void _onFocusChanged() {
    if (_focusNode.hasFocus && !widget.editorState.isDisposed) {
      // Libera a conexão IME do AppFlowyEditor no Android/iOS para o TextField
      // de código receber digitação sem conflito com o teclado virtual.
      if (widget.editorState.selection != null) {
        widget.editorState.selection = null;
      }
    }
  }

  @override
  void didUpdateWidget(covariant CodeBlockComponentWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    final nodeCode = widget.node.attributes[CodeBlockKeys.code] as String? ?? '';
    if (nodeCode != _controller.text) {
      _controller.value = TextEditingValue(
        text: nodeCode,
        selection: TextSelection.collapsed(offset: nodeCode.length),
      );
    }
    _language = widget.node.attributes[CodeBlockKeys.language] as String? ?? 'texto';
  }

  @override
  void dispose() {
    _focusNode.removeListener(_onFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _commit({String? code, String? language}) async {
    final tx = widget.editorState.transaction
      ..updateNode(widget.node, {
        CodeBlockKeys.code: code ?? _controller.text,
        CodeBlockKeys.language: language ?? _language,
      });
    await widget.editorState.apply(tx);
  }

  Future<void> _deleteBlock() async {
    final tx = widget.editorState.transaction;
    final path = widget.node.path;
    tx.deleteNode(widget.node);
    // Garante ao menos um bloco editável no documento.
    if (widget.editorState.document.root.children.length <= 1) {
      tx.insertNode(path, paragraphNode());
    }
    await widget.editorState.apply(tx);
  }

  Future<void> _copyCode() async {
    await Clipboard.setData(ClipboardData(text: _controller.text));
    if (!mounted) return;
    setState(() => _copied = true);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (mounted) setState(() => _copied = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final step = widget.lineSpacing;
    final snapToLines = step != null && step > 0;
    final card = Container(
      margin: EdgeInsets.symmetric(vertical: snapToLines ? 4 : 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.7),
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5))),
            ),
            child: Row(
              children: [
                Icon(LucideIcons.code, size: 14, color: theme.colorScheme.onSurfaceVariant),
                const SizedBox(width: 8),
                DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: CodeBlockKeys.supportedLanguages.contains(_language) ? _language : 'texto',
                    isDense: true,
                    style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                    items: CodeBlockKeys.supportedLanguages
                        .map((lang) => DropdownMenuItem(value: lang, child: Text(lang)))
                        .toList(),
                    onChanged: (v) {
                      if (v == null) return;
                      setState(() => _language = v);
                      unawaited(_commit(language: v));
                    },
                  ),
                ),
                const Spacer(),
                IconButton(
                  tooltip: _copied ? 'Copiado!' : 'Copiar código',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(_copied ? LucideIcons.check : LucideIcons.copy, size: 15),
                  onPressed: _copyCode,
                ),
                IconButton(
                  tooltip: 'Remover bloco',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(LucideIcons.trash2, size: 15),
                  onPressed: _deleteBlock,
                ),
              ],
            ),
          ),
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (!widget.editorState.isDisposed) {
                widget.editorState.selection = null;
              }
              _focusNode.requestFocus();
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: TextField(
                controller: _controller,
                focusNode: _focusNode,
                maxLines: null,
                minLines: 2,
                keyboardType: TextInputType.multiline,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 13.5,
                  height: 1.5,
                ),
                decoration: const InputDecoration(
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  hintText: '// Digite ou cole seu código aqui...',
                ),
                onTap: () {
                  if (!widget.editorState.isDisposed) {
                    widget.editorState.selection = null;
                  }
                },
                onChanged: (v) => unawaited(_commit(code: v)),
              ),
            ),
          ),
        ],
      ),
    );
    if (snapToLines) {
      return _SnapHeightToStep(step: step, child: card);
    }
    return card;
  }
}

/// Ajusta a altura de layout para um múltiplo inteiro exato de [step],
/// mantendo as linhas de texto abaixo do bloco perfeitamente alinhadas às
/// pautas do papel (em qualquer fonte, escala ou quantidade de linhas).
class _SnapHeightToStep extends SingleChildRenderObjectWidget {
  const _SnapHeightToStep({
    required this.step,
    required super.child,
  });

  final double step;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderSnapHeightToStep(step: step);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderSnapHeightToStep renderObject,
  ) {
    renderObject.step = step;
  }
}

class _RenderSnapHeightToStep extends RenderProxyBox {
  _RenderSnapHeightToStep({required double step}) : _step = step;

  double _step;
  double get step => _step;
  set step(double value) {
    if (_step == value) return;
    _step = value;
    markNeedsLayout();
  }

  double _verticalOffset() {
    final c = child;
    if (c == null) return 0.0;
    final diff = size.height - c.size.height;
    return diff > 0 ? diff / 2.0 : 0.0;
  }

  @override
  void performLayout() {
    final c = child;
    if (c == null) {
      size = constraints.smallest;
      return;
    }
    final width = constraints.hasBoundedWidth ? constraints.maxWidth : null;
    c.layout(
      width != null
          ? BoxConstraints(
              minWidth: width,
              maxWidth: width,
            )
          : constraints.loosen(),
      parentUsesSize: true,
    );
    final childHeight = c.size.height;
    final snappedHeight = _step > 0
        ? (childHeight / _step).ceil().clamp(1, 100000) * _step
        : childHeight;
    size = constraints.constrain(Size(c.size.width, snappedHeight));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final c = child;
    if (c == null) return;
    context.paintChild(c, offset + Offset(0.0, _verticalOffset()));
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    final c = child;
    if (c == null) return false;
    final dy = _verticalOffset();
    return result.addWithPaintOffset(
      offset: Offset(0.0, dy),
      position: position,
      hitTest: (r, transformed) => c.hitTest(r, position: transformed),
    );
  }
}
