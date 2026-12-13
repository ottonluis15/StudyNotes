import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/utils/debouncer.dart';
import '../../../core/widgets/empty_state.dart';
import '../domain/search_result.dart';

/// Renderiza trechos retornados pelo FTS5 destacando segmentos entre « e ».
class HighlightedSnippet extends StatelessWidget {
  const HighlightedSnippet({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final spans = <TextSpan>[];
    final pattern = RegExp(r'«([^»]+)»');
    var cursor = 0;

    for (final match in pattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(
        TextSpan(
          text: match.group(1),
          style: TextStyle(
            fontWeight: FontWeight.w700,
            color: theme.colorScheme.primary,
            backgroundColor:
                theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }

    return RichText(
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: theme.textTheme.bodySmall
            ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        children: spans,
      ),
    );
  }
}

/// Abre a Command Palette (Ctrl/Cmd+K) no desktop para busca global instantânea.
Future<void> showCommandPalette(
  BuildContext context,
  WidgetRef ref, {
  required ValueChanged<SearchResult> onSelectResult,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _CommandPaletteDialog(onSelectResult: onSelectResult),
  );
}

class _CommandPaletteDialog extends ConsumerStatefulWidget {
  const _CommandPaletteDialog({required this.onSelectResult});

  final ValueChanged<SearchResult> onSelectResult;

  @override
  ConsumerState<_CommandPaletteDialog> createState() =>
      _CommandPaletteDialogState();
}

class _CommandPaletteDialogState extends ConsumerState<_CommandPaletteDialog> {
  final TextEditingController _controller = TextEditingController();
  late final FocusNode _searchFocusNode;
  final Debouncer _debouncer =
      Debouncer(delay: const Duration(milliseconds: 120));
  List<SearchResult> _results = const [];
  bool _loading = true;
  String? _error;
  int _selectedIndex = 0;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _searchFocusNode = FocusNode(onKeyEvent: _handleKeyEvent);
    unawaited(_search(''));
  }

  @override
  void dispose() {
    _controller.dispose();
    _searchFocusNode.dispose();
    _debouncer.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_results.isEmpty) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      setState(() {
        _selectedIndex = (_selectedIndex + 1) % _results.length;
      });
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      setState(() {
        _selectedIndex =
            (_selectedIndex - 1 + _results.length) % _results.length;
      });
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _search(String query) async {
    final reqId = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results =
          await ref.read(searchRepositoryProvider).searchNotes(query: query);
      if (!mounted || reqId != _requestId) return;
      setState(() {
        _results = results;
        _selectedIndex = 0;
        _loading = false;
      });
    } catch (e) {
      if (!mounted || reqId != _requestId) return;
      setState(() {
        _loading = false;
        _error = 'Erro ao buscar notas: $e';
      });
    }
  }

  void _openSelected(SearchResult item) {
    Navigator.of(context).pop();
    widget.onSelectResult(item);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 460),
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: TextField(
                controller: _controller,
                focusNode: _searchFocusNode,
                autofocus: true,
                onChanged: (v) {
                  setState(() {});
                  _debouncer.run(() => _search(v));
                },
                onSubmitted: (_) {
                  if (_results.isNotEmpty) {
                    _openSelected(
                      _results[_selectedIndex.clamp(0, _results.length - 1)],
                    );
                  }
                },
                decoration: InputDecoration(
                  hintText: 'Ir para nota por título, conteúdo ou #tag...',
                  prefixIcon: const Icon(LucideIcons.search, size: 18),
                  suffixIcon: _controller.text.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Limpar busca',
                          icon: const Icon(LucideIcons.x, size: 16),
                          onPressed: () {
                            _debouncer.dispose();
                            _controller.clear();
                            unawaited(_search(''));
                          },
                        ),
                ),
              ),
            ),
            const Divider(),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? EmptyState(
                          icon: LucideIcons.triangleAlert,
                          title: 'Erro ao buscar',
                          subtitle: _error!,
                          actionLabel: 'Tentar novamente',
                          onAction: () => unawaited(_search(_controller.text)),
                        )
                      : _results.isEmpty
                          ? EmptyState(
                              icon: LucideIcons.searchX,
                              title: 'Nenhum resultado encontrado',
                              subtitle: _controller.text.trim().isEmpty
                                  ? 'Crie uma nota para encontrá-la rapidamente aqui.'
                                  : 'Tente outro termo ou pressione Esc para fechar.',
                            )
                          : ListView.builder(
                              itemCount: _results.length,
                              itemBuilder: (_, i) {
                                final item = _results[i];
                                final isHighlighted = i == _selectedIndex;
                                return ListTile(
                                  selected: isHighlighted,
                                  selectedTileColor: theme
                                      .colorScheme.primaryContainer
                                      .withValues(alpha: 0.35),
                                  leading: CircleAvatar(
                                    radius: 5,
                                    backgroundColor: SubjectPalette.parseHex(
                                      item.subjectColorHex,
                                    ),
                                  ),
                                  title: Text(
                                    item.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (item.snippet.trim().isNotEmpty)
                                        HighlightedSnippet(text: item.snippet),
                                      if (item.tags.isNotEmpty)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 2),
                                          child: Wrap(
                                            spacing: 4,
                                            children: item.tags
                                                .take(3)
                                                .map(
                                                  (t) => Text(
                                                    '#${t.name}',
                                                    style: theme
                                                        .textTheme.labelSmall
                                                        ?.copyWith(
                                                      color: SubjectPalette
                                                          .parseHex(t.colorHex),
                                                    ),
                                                  ),
                                                )
                                                .toList(),
                                          ),
                                        ),
                                    ],
                                  ),
                                  trailing: Text(
                                    item.subjectName,
                                    style: theme.textTheme.labelSmall,
                                  ),
                                  onTap: () => _openSelected(item),
                                );
                              },
                            ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Row(
                children: [
                  Text(
                    '↑↓ navega · Enter abre · Esc fecha',
                    style: theme.textTheme.labelSmall,
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      Navigator.of(context).pop();
                      context.push('/search');
                    },
                    child: const Text('Busca avançada e tags'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
