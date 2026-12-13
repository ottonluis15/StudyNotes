import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/widgets/empty_state.dart';
import '../../editor/export/export_actions.dart';
import '../../editor/export/export_note.dart';
import '../../notes/presentation/notes_providers.dart';
import '../domain/subject_entity.dart';
import 'subject_form_dialog.dart';
import 'subjects_providers.dart';

/// Tela inicial de Matérias para celular (layout compacto).
class SubjectsPage extends ConsumerStatefulWidget {
  const SubjectsPage({super.key});

  @override
  ConsumerState<SubjectsPage> createState() => _SubjectsPageState();
}

class _SubjectsPageState extends ConsumerState<SubjectsPage> {
  bool _showArchived = false;
  bool _gridMode = true;

  @override
  Widget build(BuildContext context) {
    final subjectsAsync = _showArchived
        ? ref.watch(archivedSubjectsProvider)
        : ref.watch(activeSubjectsProvider);
    final trashCount = ref.watch(trashCountProvider).valueOrNull ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Matérias', overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: _gridMode ? 'Ver em lista' : 'Ver em grade',
            icon: Icon(_gridMode ? LucideIcons.list : LucideIcons.layoutGrid),
            onPressed: () => setState(() => _gridMode = !_gridMode),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Buscar e Tags',
            icon: const Icon(LucideIcons.search),
            onPressed: () => context.push('/search'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Lixeira',
            icon: Badge(
              isLabelVisible: trashCount > 0,
              label: Text('$trashCount'),
              child: const Icon(LucideIcons.trash2),
            ),
            onPressed: () => context.push('/trash'),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Configurações',
            icon: const Icon(LucideIcons.settings),
            onPressed: () => context.push('/settings'),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
            child: SegmentedButton<bool>(
              segments: const [
                ButtonSegment(
                  value: false,
                  label: Text('Ativas'),
                  icon: Icon(LucideIcons.folderOpen, size: 16),
                ),
                ButtonSegment(
                  value: true,
                  label: Text('Arquivadas'),
                  icon: Icon(LucideIcons.archive, size: 16),
                ),
              ],
              selected: {_showArchived},
              onSelectionChanged: (v) =>
                  setState(() => _showArchived = v.first),
            ),
          ),
          Expanded(
            child: subjectsAsync.when(
              data: (subjects) {
                if (subjects.isEmpty) {
                  return EmptyState(
                    icon: _showArchived
                        ? LucideIcons.archive
                        : LucideIcons.bookOpen,
                    title: _showArchived
                        ? 'Nenhuma matéria arquivada'
                        : 'Nenhuma matéria criada',
                    subtitle: _showArchived
                        ? 'Matérias arquivadas ficam guardadas aqui.'
                        : 'Crie matérias para organizar suas notas por disciplina.',
                    actionLabel:
                        _showArchived ? null : 'Criar primeira matéria',
                    onAction: _showArchived
                        ? null
                        : () => showSubjectFormDialog(context),
                  );
                }

                if (_gridMode) {
                  final scaler = MediaQuery.textScalerOf(context);
                  final styles = Theme.of(context).textTheme;
                  final title = styles.titleMedium!;
                  final caption = styles.bodySmall!;
                  final titleHeight =
                      scaler.scale(title.fontSize!) * (title.height ?? 1.5);
                  final captionHeight =
                      scaler.scale(caption.fontSize!) * (caption.height ?? 1.5);
                  return LayoutBuilder(
                    builder: (context, constraints) => GridView.builder(
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                        crossAxisCount:
                            constraints.maxWidth >= 128 + 12 * scaler.scale(16)
                                ? 2
                                : 1,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                        mainAxisExtent: 100 + 2 * titleHeight + captionHeight,
                      ),
                      itemCount: subjects.length,
                      itemBuilder: (_, i) => _SubjectCard(
                        subject: subjects[i],
                        onTap: () => _openSubject(subjects[i]),
                        onAction: (a) => _handleAction(a, subjects[i]),
                      ),
                    ),
                  );
                }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                  itemCount: subjects.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (_, i) => _SubjectListTile(
                    subject: subjects[i],
                    onTap: () => _openSubject(subjects[i]),
                    onAction: (a) => _handleAction(a, subjects[i]),
                  ),
                );
              },
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (err, _) => EmptyState(
                icon: LucideIcons.triangleAlert,
                title: 'Erro ao carregar matérias',
                subtitle: '$err',
                actionLabel: 'Tentar novamente',
                onAction: () => ref.invalidate(
                  _showArchived
                      ? archivedSubjectsProvider
                      : activeSubjectsProvider,
                ),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: _showArchived
          ? null
          : FloatingActionButton.extended(
              onPressed: () => showSubjectFormDialog(context),
              icon: const Icon(LucideIcons.plus),
              label: const Text('Nova matéria'),
            ),
    );
  }

  void _openSubject(SubjectEntity subject) {
    ref.read(selectedSubjectIdProvider.notifier).state = subject.id;
    ref.read(workspaceSectionProvider.notifier).state =
        WorkspaceSection.subject;
    ref.read(selectedNoteIdProvider.notifier).state = null;
  }

  Future<void> _handleAction(String action, SubjectEntity subject) async {
    final repo = ref.read(subjectRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (action) {
        case 'edit':
          await showSubjectFormDialog(context, existing: subject);
        case 'export_pdf':
          await exportSubjectWithPicker(
            context,
            ref,
            subject: subject,
            format: ExportFormat.pdf,
          );
        case 'export_markdown':
          await exportSubjectWithPicker(
            context,
            ref,
            subject: subject,
            format: ExportFormat.markdown,
          );
        case 'archive':
          await repo.setArchived(subject.id, archived: !subject.isArchived);
          if (!mounted) return;
          messenger.showSnackBar(
            SnackBar(
              content: Text(
                subject.isArchived
                    ? 'Matéria "${subject.name}" desarquivada.'
                    : 'Matéria "${subject.name}" arquivada.',
              ),
            ),
          );
        case 'delete':
          if (!await confirmDeleteSubject(context, subject)) return;
          await repo.moveToTrash(subject.id);
          if (!mounted) return;
          messenger.showSnackBar(
            SnackBar(
              content: Text('Matéria "${subject.name}" movida para a lixeira.'),
              action: SnackBarAction(
                label: 'Desfazer',
                onPressed: () async {
                  try {
                    await repo.restoreFromTrash(subject.id);
                  } catch (e) {
                    if (mounted) {
                      messenger.showSnackBar(
                        SnackBar(content: Text('Erro ao restaurar: $e')),
                      );
                    }
                  }
                },
              ),
            ),
          );
      }
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Erro ao atualizar matéria: $e')),
      );
    }
  }
}

class _SubjectCard extends StatelessWidget {
  const _SubjectCard({
    required this.subject,
    required this.onTap,
    required this.onAction,
  });

  final SubjectEntity subject;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = SubjectPalette.parseHex(subject.colorHex);
    final date =
        DateFormat('dd/MM', 'pt_BR').format(subject.updatedAt.toLocal());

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
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: color.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      SubjectPalette.iconFor(subject.iconKey),
                      color: color,
                      size: 20,
                    ),
                  ),
                  const Spacer(),
                  _SubjectMenu(
                    isArchived: subject.isArchived,
                    onSelected: onAction,
                  ),
                ],
              ),
              const Spacer(),
              Text(
                subject.name,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 4),
              Text(
                '${subject.noteCount} ${subject.noteCount == 1 ? 'nota' : 'notas'} · $date',
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubjectListTile extends StatelessWidget {
  const _SubjectListTile({
    required this.subject,
    required this.onTap,
    required this.onAction,
  });

  final SubjectEntity subject;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final color = SubjectPalette.parseHex(subject.colorHex);
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.15),
          child: Icon(SubjectPalette.iconFor(subject.iconKey), color: color),
        ),
        title: Text(
          subject.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${subject.noteCount} ${subject.noteCount == 1 ? 'nota' : 'notas'}',
        ),
        trailing: _SubjectMenu(
          isArchived: subject.isArchived,
          onSelected: onAction,
        ),
        onTap: onTap,
      ),
    );
  }
}

class _SubjectMenu extends StatelessWidget {
  const _SubjectMenu({required this.isArchived, required this.onSelected});

  final bool isArchived;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      onSelected: onSelected,
      itemBuilder: (_) => [
        const PopupMenuItem(value: 'edit', child: Text('Editar')),
        const PopupMenuItem(
          value: 'export_pdf',
          child: Text('Exportar PDF'),
        ),
        const PopupMenuItem(
          value: 'export_markdown',
          child: Text('Exportar Markdown'),
        ),
        PopupMenuItem(
          value: 'archive',
          child: Text(isArchived ? 'Desarquivar' : 'Arquivar'),
        ),
        const PopupMenuItem(value: 'delete', child: Text('Mover para lixeira')),
      ],
    );
  }
}
