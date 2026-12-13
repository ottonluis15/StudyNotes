import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../domain/subject_entity.dart';

/// Diálogo modal para criar ou editar uma Matéria (nome, cor e ícone).
Future<SubjectEntity?> showSubjectFormDialog(
  BuildContext context, {
  SubjectEntity? existing,
}) {
  return showDialog<SubjectEntity?>(
    context: context,
    builder: (_) => _SubjectFormDialog(existing: existing),
  );
}

class _SubjectFormDialog extends ConsumerStatefulWidget {
  const _SubjectFormDialog({this.existing});

  final SubjectEntity? existing;

  @override
  ConsumerState<_SubjectFormDialog> createState() => _SubjectFormDialogState();
}

class _SubjectFormDialogState extends ConsumerState<_SubjectFormDialog> {
  late final TextEditingController _nameCtrl;
  late String _color;
  late String _icon;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.existing?.name ?? '');
    _color = widget.existing?.colorHex ?? SubjectPalette.colorHexes.first;
    _icon = widget.existing?.iconKey ?? SubjectPalette.icons.keys.first;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Informe o nome da matéria.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final repo = ref.read(subjectRepositoryProvider);
      if (widget.existing == null) {
        final created = await repo.createSubject(
          name: name,
          colorHex: _color,
          iconKey: _icon,
        );
        if (mounted) Navigator.of(context).pop(created);
      } else {
        await repo.updateSubject(
          id: widget.existing!.id,
          name: name,
          colorHex: _color,
          iconKey: _icon,
        );
        if (mounted) Navigator.of(context).pop(widget.existing);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = 'Erro ao salvar matéria: $e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isEditing = widget.existing != null;
    final preview = SubjectPalette.parseHex(_color);

    return AlertDialog(
      title: Text(isEditing ? 'Editar matéria' : 'Nova matéria'),
      content: SizedBox(
        width: 390,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: preview.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(SubjectPalette.iconFor(_icon), color: preview),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextField(
                      controller: _nameCtrl,
                      autofocus: true,
                      onSubmitted: (_) => _submit(),
                      decoration: InputDecoration(
                        hintText: 'Ex.: Cálculo II, Biologia...',
                        errorText: _error,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text('Cor', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: SubjectPalette.colorHexes.map((hex) {
                  final selected = hex == _color;
                  return InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => setState(() => _color = hex),
                    child: Container(
                      width: 30,
                      height: 30,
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
                      child: selected
                          ? const Icon(
                              Icons.check,
                              size: 15,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 16),
              Text('Ícone', style: theme.textTheme.labelLarge),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: SubjectPalette.icons.entries.map((entry) {
                  final selected = entry.key == _icon;
                  return InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => setState(() => _icon = entry.key),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: selected
                            ? preview.withValues(alpha: 0.2)
                            : theme.colorScheme.surfaceContainerHighest
                                .withValues(alpha: 0.5),
                        borderRadius: BorderRadius.circular(10),
                        border: selected
                            ? Border.all(color: preview, width: 1.5)
                            : null,
                      ),
                      child: Icon(
                        entry.value,
                        size: 19,
                        color: selected
                            ? preview
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _submit,
          child: Text(isEditing ? 'Salvar' : 'Criar'),
        ),
      ],
    );
  }
}

/// Diálogo de confirmação para mover matéria (e notas ativas) para a lixeira.
Future<bool> confirmDeleteSubject(
  BuildContext context,
  SubjectEntity subject,
) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Mover matéria para a lixeira?'),
      content: Text(
        subject.noteCount > 0
            ? 'A matéria "${subject.name}" e suas ${subject.noteCount} nota(s) '
                'irão para a lixeira e poderão ser restauradas depois.'
            : 'A matéria "${subject.name}" irá para a lixeira e poderá ser '
                'restaurada depois.',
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
          child: const Text('Mover para lixeira'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
