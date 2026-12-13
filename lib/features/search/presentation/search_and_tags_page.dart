import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/utils/debouncer.dart';
import '../../../core/widgets/empty_state.dart';
import '../../subjects/presentation/subjects_providers.dart';
import '../../tags/domain/tag_entity.dart';
import '../../tags/presentation/tag_picker_dialog.dart';
import '../../tags/presentation/tags_providers.dart';
import '../domain/search_result.dart';
import 'command_palette_dialog.dart';

/// Tela de Busca Global (FTS5) + Gerenciamento completo de Tags.
class SearchAndTagsPage extends ConsumerStatefulWidget {
  const SearchAndTagsPage({super.key, this.onResultSelected});

  final ValueChanged<SearchResult>? onResultSelected;

  @override
  ConsumerState<SearchAndTagsPage> createState() => _SearchAndTagsPageState();
}

class _SearchAndTagsPageState extends ConsumerState<SearchAndTagsPage>
    with SingleTickerProviderStateMixin {
  late final TabController _tabController;
  final TextEditingController _queryController = TextEditingController();
  final Debouncer _debouncer =
      Debouncer(delay: const Duration(milliseconds: 150));

  String? _selectedSubjectId;
  final Set<String> _selectedTagIds = {};
  bool _includeArchived = false;
  bool _loading = false;
  String? _error;
  List<SearchResult> _results = const [];
  int _requestId = 0;

  bool get _hasActiveFilters =>
      _queryController.text.trim().isNotEmpty ||
      _selectedSubjectId != null ||
      _selectedTagIds.isNotEmpty ||
      _includeArchived;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    unawaited(_runSearch());
  }

  @override
  void dispose() {
    _tabController.dispose();
    _queryController.dispose();
    _debouncer.dispose();
    super.dispose();
  }

  Future<void> _runSearch() async {
    final reqId = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final results = await ref.read(searchRepositoryProvider).searchNotes(
            query: _queryController.text,
            subjectId: _selectedSubjectId,
            tagIds: _selectedTagIds,
            includeArchived: _includeArchived,
          );
      if (mounted && reqId == _requestId) {
        setState(() {
          _results = results;
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted && reqId == _requestId) {
        setState(() {
          _loading = false;
          _error = 'Erro na busca: $e';
        });
      }
    }
  }

  void _clearFilters() {
    _debouncer.dispose();
    _queryController.clear();
    setState(() {
      _selectedSubjectId = null;
      _selectedTagIds.clear();
      _includeArchived = false;
    });
    unawaited(_runSearch());
  }

  void _openResult(SearchResult result) {
    if (widget.onResultSelected != null) {
      widget.onResultSelected!(result);
      return;
    }
    ref.read(selectedSubjectIdProvider.notifier).state = result.subjectId;
    ref.read(selectedNoteIdProvider.notifier).state = result.noteId;
    ref.read(workspaceSectionProvider.notifier).state =
        WorkspaceSection.subject;
    context.pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Busca e Tags'),
        bottom: TabBar(
          controller: _tabController,
          tabs: const [
            Tab(icon: Icon(LucideIcons.search, size: 16), text: 'Buscar notas'),
            Tab(icon: Icon(LucideIcons.tags, size: 16), text: 'Gerenciar tags'),
          ],
        ),
      ),
      body: TabBarView(
        controller: _tabController,
        children: [_buildSearchTab(context), _buildTagsTab(context)],
      ),
    );
  }

  Widget _buildSearchTab(BuildContext context) {
    final theme = Theme.of(context);
    final subjectsAsync = ref.watch(allSubjectsProvider);
    final tagsAsync = ref.watch(allTagsProvider);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
          child: TextField(
            controller: _queryController,
            autofocus: true,
            onChanged: (_) {
              setState(() {});
              _debouncer.run(_runSearch);
            },
            decoration: InputDecoration(
              hintText: 'Buscar por título, conteúdo ou #tag...',
              prefixIcon: const Icon(LucideIcons.search, size: 18),
              suffixIcon: _queryController.text.isEmpty
                  ? null
                  : IconButton(
                      tooltip: 'Limpar busca',
                      icon: const Icon(LucideIcons.x, size: 16),
                      onPressed: () {
                        _debouncer.dispose();
                        _queryController.clear();
                        setState(() {});
                        unawaited(_runSearch());
                      },
                    ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              subjectsAsync.maybeWhen(
                data: (subjects) {
                  final safeSubjectId =
                      subjects.any((s) => s.id == _selectedSubjectId)
                          ? _selectedSubjectId
                          : null;
                  return DropdownButton<String?>(
                    value: safeSubjectId,
                    hint: const Text('Todas as matérias'),
                    isDense: true,
                    items: [
                      const DropdownMenuItem<String?>(
                        value: null,
                        child: Text('Todas as matérias'),
                      ),
                      ...subjects.map(
                        (s) => DropdownMenuItem<String?>(
                          value: s.id,
                          child: Text(s.name),
                        ),
                      ),
                    ],
                    onChanged: (v) {
                      setState(() => _selectedSubjectId = v);
                      unawaited(_runSearch());
                    },
                  );
                },
                orElse: () => const SizedBox.shrink(),
              ),
              FilterChip(
                label: const Text('Incluir arquivadas'),
                selected: _includeArchived,
                onSelected: (v) {
                  setState(() => _includeArchived = v);
                  unawaited(_runSearch());
                },
              ),
              if (_hasActiveFilters)
                TextButton.icon(
                  onPressed: _clearFilters,
                  icon: const Icon(LucideIcons.rotateCcw, size: 14),
                  label: const Text('Limpar filtros'),
                ),
            ],
          ),
        ),
        tagsAsync.maybeWhen(
          data: (tags) {
            if (tags.isEmpty) return const SizedBox.shrink();
            return SizedBox(
              height: 42,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16),
                children: tags.map((tag) {
                  final active = _selectedTagIds.contains(tag.id);
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: FilterChip(
                      avatar: CircleAvatar(
                        backgroundColor: SubjectPalette.parseHex(tag.colorHex),
                        radius: 4,
                      ),
                      label: Text('#${tag.name}'),
                      selected: active,
                      onSelected: (selected) {
                        setState(() => selected
                            ? _selectedTagIds.add(tag.id)
                            : _selectedTagIds.remove(tag.id));
                        unawaited(_runSearch());
                      },
                    ),
                  );
                }).toList(),
              ),
            );
          },
          orElse: () => const SizedBox.shrink(),
        ),
        if (!_loading && _error == null && _results.isNotEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 2),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '${_results.length} ${_results.length == 1 ? 'resultado' : 'resultados'}',
                style: theme.textTheme.labelSmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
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
                      onAction: () => unawaited(_runSearch()),
                    )
                  : _results.isEmpty
                      ? EmptyState(
                          icon: LucideIcons.searchX,
                          title: 'Nenhum resultado encontrado',
                          subtitle: _hasActiveFilters
                              ? 'Nenhuma nota corresponde aos termos ou filtros selecionados.'
                              : 'Crie notas para pesquisar por título, conteúdo ou tags.',
                          actionLabel:
                              _hasActiveFilters ? 'Limpar filtros' : null,
                          onAction: _hasActiveFilters ? _clearFilters : null,
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.all(16),
                          itemCount: _results.length,
                          separatorBuilder: (context, index) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, i) => _SearchResultCard(
                            result: _results[i],
                            onTap: () => _openResult(_results[i]),
                          ),
                        ),
        ),
      ],
    );
  }

  Widget _buildTagsTab(BuildContext context) {
    final tagsAsync = ref.watch(allTagsProvider);
    return Scaffold(
      body: tagsAsync.when(
        data: (tags) {
          if (tags.isEmpty) {
            return EmptyState(
              icon: LucideIcons.tags,
              title: 'Nenhuma tag criada',
              subtitle:
                  'Tags cruzam temas entre matérias (ex.: prova, revisão, fórmula).',
              actionLabel: 'Criar primeira tag',
              onAction: () => _openTagForm(context),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
            itemCount: tags.length,
            separatorBuilder: (context, index) => const SizedBox(height: 8),
            itemBuilder: (_, i) {
              final tag = tags[i];
              final color = SubjectPalette.parseHex(tag.colorHex);
              return Card(
                child: ListTile(
                  leading: CircleAvatar(
                    backgroundColor: color.withValues(alpha: 0.18),
                    child: Icon(LucideIcons.tag, color: color, size: 18),
                  ),
                  title: Text(
                    '#${tag.name}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    '${tag.noteCount} ${tag.noteCount == 1 ? 'nota' : 'notas'}',
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Filtrar notas por esta tag',
                        icon: const Icon(LucideIcons.search, size: 18),
                        onPressed: () {
                          setState(() => _selectedTagIds
                            ..clear()
                            ..add(tag.id));
                          _tabController.animateTo(0);
                          unawaited(_runSearch());
                        },
                      ),
                      IconButton(
                        tooltip: 'Editar tag',
                        icon: const Icon(LucideIcons.pencil, size: 18),
                        onPressed: () => _openTagForm(context, existing: tag),
                      ),
                      IconButton(
                        tooltip: 'Excluir tag',
                        icon: const Icon(LucideIcons.trash2, size: 18),
                        onPressed: () => _confirmDeleteTag(context, tag),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => EmptyState(
          icon: LucideIcons.triangleAlert,
          title: 'Erro ao carregar tags',
          subtitle: '$err',
          actionLabel: 'Tentar novamente',
          onAction: () => ref.invalidate(allTagsProvider),
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openTagForm(context),
        icon: const Icon(LucideIcons.plus),
        label: const Text('Nova tag'),
      ),
    );
  }

  Future<void> _openTagForm(BuildContext context, {TagEntity? existing}) async {
    final result = await showTagFormDialog(context, existing: existing);
    if (result != null && mounted) {
      unawaited(_runSearch());
    }
  }

  Future<void> _confirmDeleteTag(BuildContext context, TagEntity tag) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir tag?'),
        content: Text(
          'A tag "#${tag.name}" será removida das notas sem apagar nenhuma nota.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref.read(tagRepositoryProvider).deleteTag(tag.id);
      if (!mounted) return;
      setState(() => _selectedTagIds.remove(tag.id));
      unawaited(_runSearch());
      messenger.showSnackBar(
        SnackBar(content: Text('Tag "#${tag.name}" excluída.')),
      );
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(content: Text('Erro ao excluir tag: $e')),
        );
      }
    }
  }
}

class _SearchResultCard extends StatelessWidget {
  const _SearchResultCard({required this.result, required this.onTap});

  final SearchResult result;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = SubjectPalette.parseHex(result.subjectColorHex);
    final date = DateFormat('dd/MM/yyyy HH:mm', 'pt_BR')
        .format(result.updatedAt.toLocal());

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      result.subjectName,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: color,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    date,
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                result.title,
                style: theme.textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              if (result.snippet.trim().isNotEmpty) ...[
                const SizedBox(height: 4),
                HighlightedSnippet(text: result.snippet),
              ],
              if (result.tags.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  children: result.tags.map((tag) {
                    final tagColor = SubjectPalette.parseHex(tag.colorHex);
                    return Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: tagColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        '#${tag.name}',
                        style: theme.textTheme.labelSmall
                            ?.copyWith(color: tagColor),
                      ),
                    );
                  }).toList(),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
