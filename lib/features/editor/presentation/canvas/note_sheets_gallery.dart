import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../../app/di/providers.dart';
import '../../../../core/layout/breakpoints.dart';
import '../../../notes/domain/note_entity.dart';
import '../../../notes/presentation/note_sheet_thumbnail.dart';
import '../../application/note_images.dart';

enum _GalleryTab { summary, pages, bookmarks }

/// Abre a galeria visual de todas as folhas de uma nota (Desktop e Mobile)
/// com abas `Sumário`, `Folhas` e `Marcadas (N)` e localização rápida.
Future<int?> showNoteSheetsGallery(
  BuildContext context, {
  required List<SheetPreviewData> sheets,
  required int currentIndex,
  required NoteImages images,
  String? noteTitle,
  void Function(int pageIndex, bool bookmarked)? onToggleBookmark,
}) {
  final isCompact = Breakpoints.isCompact(context);
  final body = _NoteSheetsGalleryView(
    sheets: sheets,
    currentIndex: currentIndex,
    images: images,
    noteTitle: noteTitle,
    onToggleBookmark: onToggleBookmark,
  );

  if (isCompact) {
    return showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.86,
          child: body,
        ),
      ),
    );
  }

  return showDialog<int>(
    context: context,
    builder: (ctx) => Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 680),
        child: body,
      ),
    ),
  );
}

/// Abre a galeria visual carregando todas as folhas diretamente do SQLite
/// (usado pela Central da Matéria para inspecionar e pular direto a uma folha).
Future<int?> showNoteSheetsGalleryFromDb(
  BuildContext context,
  WidgetRef ref, {
  required NoteEntity note,
  int currentIndex = 0,
}) {
  final isCompact = Breakpoints.isCompact(context);
  final key = (
    noteId: note.id,
    updatedAtMs: note.updatedAt.millisecondsSinceEpoch,
  );

  final loader = Consumer(
    builder: (ctx, ref, _) {
      final sheetsAsync = ref.watch(noteAllSheetsProvider(key));
      final images = NoteImages(ref.watch(databaseProvider));
      return sheetsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(LucideIcons.triangleAlert, size: 28),
                const SizedBox(height: 10),
                Text(
                  'Não foi possível carregar as folhas: $err',
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 12),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Fechar'),
                ),
              ],
            ),
          ),
        ),
        data: (sheets) => _NoteSheetsGalleryView(
          sheets: sheets,
          currentIndex: currentIndex.clamp(0, math.max(0, sheets.length - 1)),
          images: images,
          noteTitle: note.title,
        ),
      );
    },
  );

  if (isCompact) {
    return showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
        child: SizedBox(
          height: MediaQuery.sizeOf(ctx).height * 0.86,
          child: loader,
        ),
      ),
    );
  }

  return showDialog<int>(
    context: context,
    builder: (ctx) => Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 680),
        child: loader,
      ),
    ),
  );
}

class _NoteSheetsGalleryView extends StatefulWidget {
  const _NoteSheetsGalleryView({
    required this.sheets,
    required this.currentIndex,
    required this.images,
    this.noteTitle,
    this.onToggleBookmark,
  });

  final List<SheetPreviewData> sheets;
  final int currentIndex;
  final NoteImages images;
  final String? noteTitle;
  final void Function(int pageIndex, bool bookmarked)? onToggleBookmark;

  @override
  State<_NoteSheetsGalleryView> createState() => _NoteSheetsGalleryViewState();
}

class _NoteSheetsGalleryViewState extends State<_NoteSheetsGalleryView> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();

  _GalleryTab _tab = _GalleryTab.pages;
  String _query = '';
  late final Map<int, bool> _bookmarked = {
    for (final s in widget.sheets) s.index: s.bookmarked,
  };

  @override
  void dispose() {
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  bool _isBookmarked(int index) => _bookmarked[index] ?? false;

  int get _bookmarkCount =>
      widget.sheets.where((s) => _isBookmarked(s.index)).length;

  void _toggleBookmark(int index) {
    final next = !_isBookmarked(index);
    setState(() => _bookmarked[index] = next);
    widget.onToggleBookmark?.call(index, next);
  }

  String _normalize(String raw) {
    const map = {
      'á': 'a', 'à': 'a', 'â': 'a', 'ã': 'a', 'ä': 'a',
      'é': 'e', 'è': 'e', 'ê': 'e', 'ë': 'e',
      'í': 'i', 'ì': 'i', 'î': 'i', 'ï': 'i',
      'ó': 'o', 'ò': 'o', 'ô': 'o', 'õ': 'o', 'ö': 'o',
      'ú': 'u', 'ù': 'u', 'û': 'u', 'ü': 'u',
      'ç': 'c',
    };
    final lower = raw.toLowerCase();
    final buf = StringBuffer();
    for (final ch in lower.characters) {
      buf.write(map[ch] ?? ch);
    }
    return buf.toString();
  }

  String _snippetFor(SheetPreviewData sheet, String normQuery) {
    final raw = sheet.searchableText.replaceAll('\n', ' ').trim();
    if (raw.isEmpty) {
      final parts = <String>[];
      if (sheet.imageCount > 0) {
        parts.add(
          '${sheet.imageCount} ${sheet.imageCount == 1 ? 'imagem' : 'imagens'}',
        );
      }
      if (sheet.drawingCount > 0) {
        parts.add(
          '${sheet.drawingCount} ${sheet.drawingCount == 1 ? 'desenho' : 'desenhos'}',
        );
      }
      return parts.isEmpty ? 'Folha em branco' : parts.join(' · ');
    }
    if (normQuery.isEmpty) {
      return raw.length > 96 ? '${raw.substring(0, 96)}…' : raw;
    }
    final normText = _normalize(raw);
    final idx = normText.indexOf(normQuery);
    if (idx < 0) {
      return raw.length > 96 ? '${raw.substring(0, 96)}…' : raw;
    }
    final start = math.max(0, idx - 22);
    final end = math.min(raw.length, idx + normQuery.length + 52);
    return '${start > 0 ? '…' : ''}${raw.substring(start, end)}${end < raw.length ? '…' : ''}';
  }

  List<SheetPreviewData> _filteredSheets() {
    final base = _tab == _GalleryTab.bookmarks
        ? widget.sheets.where((s) => _isBookmarked(s.index)).toList()
        : widget.sheets;
    final trimmed = _query.trim();
    if (trimmed.isEmpty) return base;

    final numMatch = int.tryParse(trimmed);
    final normQuery = _normalize(trimmed);
    final out = <SheetPreviewData>[];
    if (numMatch != null) {
      for (final s in base) {
        if (s.index + 1 == numMatch) {
          out.add(s);
          break;
        }
      }
    }
    for (final s in base) {
      if (numMatch != null && s.index + 1 == numMatch) continue;
      final label = 'folha ${s.index + 1}';
      final hitLabel = label.contains(normQuery) ||
          '${s.index + 1}'.contains(normQuery) ||
          'pag ${s.index + 1}'.contains(normQuery);
      final hitText = _normalize(s.searchableText).contains(normQuery);
      if (hitLabel || hitText) out.add(s);
    }
    return out;
  }

  void _submitSearch(List<SheetPreviewData> results) {
    if (_query.trim().isEmpty) {
      _searchFocus.requestFocus();
      return;
    }
    if (results.isNotEmpty) {
      Navigator.of(context).pop(results.first.index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final results = _filteredSheets();
    final normQuery = _normalize(_query.trim());
    final total = widget.sheets.length;

    return Material(
      color: scheme.surface,
      child: Column(
        children: [
          // Cabeçalho com 3 abas no estilo visual da referência + botão fechar
          LayoutBuilder(
            builder: (context, headerConstraints) {
              final compactHeader = headerConstraints.maxWidth < 440;
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  compactHeader ? 8 : 12,
                  10,
                  compactHeader ? 4 : 8,
                  10,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _GalleryTabButton(
                              key: const ValueKey('sheet-gallery-tab-summary'),
                              icon: LucideIcons.list,
                              label: 'Sumário',
                              compact: compactHeader,
                              active: _tab == _GalleryTab.summary,
                              onTap: () =>
                                  setState(() => _tab = _GalleryTab.summary),
                            ),
                            SizedBox(width: compactHeader ? 3 : 6),
                            _GalleryTabButton(
                              key: const ValueKey('sheet-gallery-tab-pages'),
                              icon: LucideIcons.layoutGrid,
                              label: 'Folhas',
                              compact: compactHeader,
                              active: _tab == _GalleryTab.pages,
                              onTap: () =>
                                  setState(() => _tab = _GalleryTab.pages),
                            ),
                            SizedBox(width: compactHeader ? 3 : 6),
                            _GalleryTabButton(
                              key: const ValueKey('sheet-gallery-tab-bookmarks'),
                              icon: LucideIcons.bookmark,
                              label: compactHeader
                                  ? '($_bookmarkCount)'
                                  : 'Marcadas ($_bookmarkCount)',
                              compact: compactHeader,
                              active: _tab == _GalleryTab.bookmarks,
                              onTap: () =>
                                  setState(() => _tab = _GalleryTab.bookmarks),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 2),
                    IconButton(
                      tooltip: 'Fechar',
                      visualDensity: VisualDensity.compact,
                      constraints: BoxConstraints(
                        minWidth: compactHeader ? 32 : 40,
                        minHeight: compactHeader ? 32 : 40,
                      ),
                      padding: EdgeInsets.zero,
                      icon: const Icon(LucideIcons.x, size: 19),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              );
            },
          ),
          Divider(
            height: 1,
            color: scheme.outlineVariant.withValues(alpha: 0.45),
          ),
          // Campo de localização + botão de busca quadrado à direita
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 44,
                    child: TextField(
                      key: const ValueKey('sheet-gallery-search'),
                      controller: _searchCtrl,
                      focusNode: _searchFocus,
                      textInputAction: TextInputAction.search,
                      style: theme.textTheme.bodyMedium,
                      decoration: InputDecoration(
                        prefixIcon: Icon(
                          LucideIcons.search,
                          size: 17,
                          color: scheme.onSurfaceVariant,
                        ),
                        hintText: 'Localizar folha (1–$total)...',
                        filled: true,
                        fillColor: scheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: scheme.outlineVariant.withValues(alpha: 0.6),
                          ),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(
                            color: scheme.primary,
                            width: 1.5,
                          ),
                        ),
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Limpar busca',
                                icon: const Icon(LucideIcons.x, size: 16),
                                onPressed: () {
                                  _searchCtrl.clear();
                                  setState(() => _query = '');
                                },
                              ),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                      onSubmitted: (_) => _submitSearch(results),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 44,
                  height: 44,
                  child: Material(
                    color: scheme.surfaceContainerHighest
                        .withValues(alpha: 0.55),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => _submitSearch(results),
                      child: Tooltip(
                        message: 'Ir para folha',
                        child: Icon(
                          LucideIcons.search,
                          size: 18,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Conteúdo principal: Sumário, Grade de Folhas ou Marcadas
          Expanded(
            child: results.isEmpty
                ? _EmptyGalleryState(
                    isBookmarksTab: _tab == _GalleryTab.bookmarks,
                    hasQuery: _query.trim().isNotEmpty,
                  )
                : _tab == _GalleryTab.summary
                    ? _buildSummaryList(context, results, normQuery)
                    : _buildThumbnailGrid(context, results),
          ),
        ],
      ),
    );
  }

  Widget _buildSummaryList(
    BuildContext context,
    List<SheetPreviewData> results,
    String normQuery,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Scrollbar(
      controller: _scrollCtrl,
      thumbVisibility: true,
      child: ListView.separated(
        controller: _scrollCtrl,
        padding: const EdgeInsets.fromLTRB(12, 2, 12, 18),
        itemCount: results.length,
        separatorBuilder: (_, __) => Divider(
          height: 1,
          color: scheme.outlineVariant.withValues(alpha: 0.35),
        ),
        itemBuilder: (ctx, i) {
          final sheet = results[i];
          final isCurrent = sheet.index == widget.currentIndex;
          final marked = _isBookmarked(sheet.index);
          return ListTile(
            key: ValueKey('sheet-gallery-summary-${sheet.index}'),
            dense: true,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
            selected: isCurrent,
            selectedTileColor: scheme.primaryContainer.withValues(alpha: 0.25),
            leading: Container(
              width: 34,
              height: 34,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: isCurrent
                    ? scheme.primary
                    : scheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(9),
              ),
              child: Text(
                '${sheet.index + 1}',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: isCurrent ? scheme.onPrimary : scheme.onSurface,
                ),
              ),
            ),
            title: Text(
              'Folha ${sheet.index + 1} · ${sheet.pageConfig.orientation.label}',
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w600,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            subtitle: Text(
              _snippetFor(sheet, normQuery),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            trailing: widget.onToggleBookmark != null
                ? IconButton(
                    tooltip: marked
                        ? 'Remover dos marcadores'
                        : 'Marcar folha',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      marked ? Icons.bookmark : LucideIcons.bookmark,
                      size: 18,
                      color: marked
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                    ),
                    onPressed: () => _toggleBookmark(sheet.index),
                  )
                : (marked
                    ? Icon(Icons.bookmark, size: 17, color: scheme.primary)
                    : null),
            onTap: () => Navigator.of(context).pop(sheet.index),
          );
        },
      ),
    );
  }

  Widget _buildThumbnailGrid(
    BuildContext context,
    List<SheetPreviewData> results,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final canToggle = widget.onToggleBookmark != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth >= 600 ? 4 : 3;
        return Scrollbar(
          controller: _scrollCtrl,
          thumbVisibility: true,
          child: GridView.builder(
            controller: _scrollCtrl,
            padding: const EdgeInsets.fromLTRB(14, 4, 18, 20),
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              crossAxisSpacing: 10,
              mainAxisSpacing: 12,
              childAspectRatio: 0.64,
            ),
            itemCount: results.length,
            itemBuilder: (ctx, i) {
              final sheet = results[i];
              final isCurrent = sheet.index == widget.currentIndex;
              final marked = _isBookmarked(sheet.index);
              final borderColor = isCurrent
                  ? scheme.primary
                  : scheme.outlineVariant.withValues(alpha: 0.55);

              return InkWell(
                key: ValueKey('sheet-gallery-tile-${sheet.index}'),
                borderRadius: BorderRadius.circular(10),
                onTap: () => Navigator.of(context).pop(sheet.index),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOutCubic,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest
                        .withValues(alpha: 0.35),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: borderColor,
                      width: isCurrent ? 2.0 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            Padding(
                              padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
                              child: SheetVisualThumbnail(
                                sheet: sheet,
                                images: widget.images,
                                borderRadius: 6,
                              ),
                            ),
                            if (canToggle || marked)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Material(
                                  color: marked
                                      ? scheme.primary
                                      : scheme.surface.withValues(alpha: 0.85),
                                  shape: const CircleBorder(),
                                  child: InkWell(
                                    key: ValueKey(
                                      'sheet-gallery-bookmark-${sheet.index}',
                                    ),
                                    customBorder: const CircleBorder(),
                                    onTap: canToggle
                                        ? () => _toggleBookmark(sheet.index)
                                        : null,
                                    child: Padding(
                                      padding: const EdgeInsets.all(5),
                                      child: Icon(
                                        marked
                                            ? Icons.bookmark
                                            : LucideIcons.bookmark,
                                        size: 13,
                                        color: marked
                                            ? scheme.onPrimary
                                            : scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 6,
                        ),
                        color: isCurrent
                            ? scheme.primaryContainer.withValues(alpha: 0.45)
                            : scheme.surfaceContainerHighest
                                .withValues(alpha: 0.55),
                        child: Text(
                          'Folha ${sheet.index + 1}',
                          textAlign: TextAlign.center,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            fontWeight:
                                isCurrent ? FontWeight.w700 : FontWeight.w500,
                            fontFeatures: const [FontFeature.tabularFigures()],
                            color: isCurrent
                                ? scheme.onPrimaryContainer
                                : scheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _GalleryTabButton extends StatelessWidget {
  const _GalleryTabButton({
    super.key,
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = active ? scheme.primary : scheme.onSurfaceVariant;

    return Material(
      color: active
          ? scheme.primary.withValues(alpha: 0.08)
          : Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: active
            ? BorderSide(color: scheme.primary, width: 1.6)
            : const BorderSide(color: Colors.transparent, width: 1.6),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 6 : 11,
            vertical: compact ? 7 : 8,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: compact ? 13 : 16, color: fg),
              SizedBox(width: compact ? 4 : 6),
              Text(
                label,
                style: (compact
                        ? theme.textTheme.labelMedium
                        : theme.textTheme.labelLarge)
                    ?.copyWith(
                  fontSize: compact ? 11.5 : null,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyGalleryState extends StatelessWidget {
  const _EmptyGalleryState({
    required this.isBookmarksTab,
    required this.hasQuery,
  });

  final bool isBookmarksTab;
  final bool hasQuery;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final message = hasQuery
        ? 'Nenhuma folha encontrada para esta busca.'
        : (isBookmarksTab
            ? 'Nenhuma folha marcada ainda.\nToque no marcador de uma folha para fixá-la aqui.'
            : 'Nenhuma folha disponível.');
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              isBookmarksTab ? LucideIcons.bookmark : LucideIcons.searchX,
              size: 28,
              color: scheme.onSurfaceVariant,
            ),
            const SizedBox(height: 10),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
