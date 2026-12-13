import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../domain/tag_entity.dart';
import 'tags_providers.dart';

/// Seleciona múltiplas tags para uma nota (com filtro e criação rápida inline).
Future<void> showTagPickerDialog(
  BuildContext context, {
  required String noteId,
  required Set<String> initialSelectedIds,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => _TagPickerDialog(
      noteId: noteId,
      initialSelectedIds: initialSelectedIds,
    ),
  );
}

/// Cria ou edita uma Tag (nome e cor).
Future<TagEntity?> showTagFormDialog(
  BuildContext context, {
  TagEntity? existing,
}) {
  return showDialog<TagEntity?>(
    context: context,
    builder: (_) => _TagFormDialog(existing: existing),
  );
}

class _TagPickerDialog extends ConsumerStatefulWidget {
  const _TagPickerDialog({
    required this.noteId,
    required this.initialSelectedIds,
  });

  final String noteId;
  final Set<String> initialSelectedIds;

  @override
  ConsumerState<_TagPickerDialog> createState() => _TagPickerDialogState();
}

class _TagPickerDialogState extends ConsumerState<_TagPickerDialog> {
  late Set<String> _selectedIds;
  final TextEditingController _quickCtrl = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _selectedIds = {...widget.initialSelectedIds};
  }

  @override
  void dispose() {
    _quickCtrl.dispose();
    super.dispose();
  }

  Future<void> _quickCreate() async {
    if (_busy) return;
    final name = _quickCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Digite um nome para criar uma nova tag.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final created = await ref.read(tagRepositoryProvider).createTag(
            name: name,
            colorHex: SubjectPalette.colorHexes[
                name.hashCode.abs() % SubjectPalette.colorHexes.length],
          );
      if (!mounted) return;
      setState(() {
        _selectedIds.add(created.id);
        _quickCtrl.clear();
        _error = null;
        _busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _formatError(e);
      });
    }
  }

  Future<void> _save() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(tagRepositoryProvider).setNoteTags(
            noteId: widget.noteId,
            tagIds: _selectedIds,
          );
      if (mounted) Navigator.of(context).pop();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = 'Erro ao salvar tags: ${_formatError(e)}';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final tagsAsync = ref.watch(allTagsProvider);
    final filter = _quickCtrl.text
        .trim()
        .replaceFirst(RegExp(r'^#+'), '')
        .toLowerCase();

    return AlertDialog(
      title: const Text('Tags da nota'),
      content: SizedBox(
        width: 360,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: TextField(
                    controller: _quickCtrl,
                    onChanged: (_) => setState(() => _error = null),
                    onSubmitted: (_) => _quickCreate(),
                    decoration: InputDecoration(
                      hintText: 'Filtrar ou criar nova tag...',
                      errorText: _error,
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                IconButton.filledTonal(
                  tooltip: 'Adicionar tag',
                  icon: const Icon(LucideIcons.plus, size: 18),
                  onPressed: _busy ? null : _quickCreate,
                ),
              ],
            ),
            const SizedBox(height: 10),
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 250),
              child: tagsAsync.when(
                data: (tags) {
                  if (tags.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Nenhuma tag criada ainda. Digite acima e toque em +.',
                      ),
                    );
                  }
                  final visible = filter.isEmpty
                      ? tags
                      : tags
                          .where((t) => t.name.toLowerCase().contains(filter))
                          .toList();
                  if (visible.isEmpty) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        'Nenhuma tag para "$filter". Toque em + para criar.',
                      ),
                    );
                  }
                  return ListView(
                    shrinkWrap: true,
                    children: visible.map((tag) {
                      return CheckboxListTile(
                        dense: true,
                        value: _selectedIds.contains(tag.id),
                        title: Row(
                          children: [
                            CircleAvatar(
                              backgroundColor:
                                  SubjectPalette.parseHex(tag.colorHex),
                              radius: 5,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text('#${tag.name}')),
                          ],
                        ),
                        onChanged: _busy
                            ? null
                            : (v) => setState(
                                  () => v == true
                                      ? _selectedIds.add(tag.id)
                                      : _selectedIds.remove(tag.id),
                                ),
                      );
                    }).toList(),
                  );
                },
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Erro ao carregar tags: $err'),
                    TextButton(
                      onPressed: () => ref.invalidate(allTagsProvider),
                      child: const Text('Tentar novamente'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(
            _selectedIds.isEmpty
                ? 'Aplicar'
                : 'Aplicar (${_selectedIds.length})',
          ),
        ),
      ],
    );
  }
}

class _TagFormDialog extends ConsumerStatefulWidget {
  const _TagFormDialog({this.existing});

  final TagEntity? existing;

  @override
  ConsumerState<_TagFormDialog> createState() => _TagFormDialogState();
}

class _TagFormDialogState extends ConsumerState<_TagFormDialog> {
  late final TextEditingController _nameCtrl;
  late String _colorHex;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _colorHex = widget.existing?.colorHex ?? SubjectPalette.colorHexes.first;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_saving) return;
    final normalized =
        _nameCtrl.text.trim().replaceFirst(RegExp(r'^#+'), '').trim();
    if (normalized.isEmpty) {
      setState(() => _error = 'Informe um nome para a tag.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = ref.read(tagRepositoryProvider);
      if (widget.existing == null) {
        final created =
            await repo.createTag(name: normalized, colorHex: _colorHex);
        if (mounted) Navigator.of(context).pop(created);
      } else {
        await repo.updateTag(
          id: widget.existing!.id,
          name: normalized,
          colorHex: _colorHex,
        );
        if (mounted) {
          Navigator.of(context).pop(
            TagEntity(
              id: widget.existing!.id,
              name: normalized,
              colorHex: _colorHex,
              noteCount: widget.existing!.noteCount,
            ),
          );
        }
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _formatError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(widget.existing == null ? 'Nova tag' : 'Editar tag'),
      content: SizedBox(
        width: 340,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              onChanged: (_) {
                if (_error != null) setState(() => _error = null);
              },
              onSubmitted: (_) => _submit(),
              decoration: InputDecoration(
                hintText: 'Ex.: prova, revisão',
                prefixText: '#',
                errorText: _error,
              ),
            ),
            const SizedBox(height: 14),
            Text('Cor', style: theme.textTheme.labelLarge),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: SubjectPalette.colorHexes.map((hex) {
                final selected = hex == _colorHex;
                return InkWell(
                  borderRadius: BorderRadius.circular(18),
                  onTap: _saving ? null : () => setState(() => _colorHex = hex),
                  child: Container(
                    width: 28,
                    height: 28,
                    decoration: BoxDecoration(
                      color: SubjectPalette.parseHex(hex),
                      shape: BoxShape.circle,
                      border: selected
                          ? Border.all(
                              color: theme.colorScheme.onSurface,
                              width: 2.5,
                            )
                          : null,
                    ),
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(widget.existing == null ? 'Criar' : 'Salvar'),
        ),
      ],
    );
  }
}

String _formatError(Object error) {
  return error
      .toString()
      .replaceFirst('Bad state: ', '')
      .replaceFirst('Invalid argument(s): ', '');
}
