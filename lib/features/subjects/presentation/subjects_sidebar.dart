import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../editor/export/export_actions.dart';
import '../../editor/export/export_note.dart';
import '../../notes/presentation/notes_providers.dart';
import '../domain/subject_entity.dart';
import 'cover_drawing_dialog.dart';
import 'subject_form_dialog.dart';
import 'subjects_providers.dart';

/// Barra lateral persistente (Desktop/Tablet) com matérias, lixeira e DragTarget
/// para mover notas arrastando-as diretamente sobre uma matéria.
class SubjectsSidebar extends ConsumerStatefulWidget {
  const SubjectsSidebar({
    super.key,
    required this.onOpenSearch,
    required this.onOpenSettings,
    this.onSubjectSelected,
  });

  final VoidCallback onOpenSearch;
  final VoidCallback onOpenSettings;
  final VoidCallback? onSubjectSelected;

  @override
  ConsumerState<SubjectsSidebar> createState() => _SubjectsSidebarState();
}

class _SubjectsSidebarState extends ConsumerState<SubjectsSidebar> {
  bool _showArchived = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final section = ref.watch(workspaceSectionProvider);
    final selectedSubjectId = ref.watch(selectedSubjectIdProvider);
    final activeAsync = ref.watch(activeSubjectsProvider);
    final archivedAsync = ref.watch(archivedSubjectsProvider);
    final trashCount = ref.watch(trashCountProvider).valueOrNull ?? 0;

    return Container(
      width: 260,
      decoration: BoxDecoration(
        border: Border(
          right: BorderSide(
            color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
      ),
      child: Material(
        color: theme.colorScheme.surface,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 10, 6),
              child: Row(
                children: [
                  Icon(
                    LucideIcons.graduationCap,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Caderno de Estudos',
                      style: theme.textTheme.titleMedium
                          ?.copyWith(fontWeight: FontWeight.w700),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Configurações',
                    icon: const Icon(LucideIcons.settings, size: 18),
                    onPressed: widget.onOpenSettings,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.only(bottom: 16),
                children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: widget.onOpenSearch,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.surfaceContainerHighest
                              .withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              LucideIcons.search,
                              size: 15,
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Buscar e tags...',
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            Text(
                              'Ctrl+K',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontSize: 10,
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  _NavTile(
                    icon: LucideIcons.house,
                    label: 'Início (Matérias)',
                    selected: section == WorkspaceSection.home,
                    onTap: () => _selectSection(WorkspaceSection.home, null),
                  ),
                  _NavTile(
                    icon: LucideIcons.files,
                    label: 'Todas as notas',
                    selected: section == WorkspaceSection.allNotes,
                    onTap: () => _selectSection(WorkspaceSection.allNotes, null),
                  ),
                  _NavTile(
                    icon: LucideIcons.pin,
                    label: 'Fixadas',
                    selected: section == WorkspaceSection.pinned,
                    onTap: () => _selectSection(WorkspaceSection.pinned, null),
                  ),
                  _NavTile(
                    icon: LucideIcons.circleHelp,
                    label: 'Tutorial',
                    selected: section == WorkspaceSection.tutorial,
                    onTap: () => _selectSection(WorkspaceSection.tutorial, null),
                  ),
                  _NavTile(
                    icon: LucideIcons.trash2,
                    label: 'Lixeira',
                    badgeCount: trashCount,
                    selected: section == WorkspaceSection.trash,
                    onTap: () => _selectSection(WorkspaceSection.trash, null),
                  ),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    child: Divider(),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 10, 4),
                    child: Row(
                      children: [
                        Text(
                          'MATÉRIAS',
                          style: theme.textTheme.labelSmall?.copyWith(
                            letterSpacing: 0.8,
                            fontWeight: FontWeight.w700,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const Spacer(),
                        IconButton(
                          tooltip: 'Nova matéria',
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(LucideIcons.plus, size: 17),
                          onPressed: () async {
                            final created = await showSubjectFormDialog(context);
                            if (created != null && mounted) {
                              _selectSection(
                                WorkspaceSection.subject,
                                created.id,
                              );
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  activeAsync.when(
                    data: (subjects) {
                      if (subjects.isEmpty) {
                        return Padding(
                          padding: const EdgeInsets.all(16),
                          child: Text(
                            'Crie sua primeira matéria para começar.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        );
                      }
                      return Column(
                        children: subjects
                            .map((s) => _buildTile(s, section, selectedSubjectId))
                            .toList(),
                      );
                    },
                    loading: () => const Center(
                      child: Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    ),
                    error: (err, _) => Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Erro ao carregar matérias: $err',
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: theme.colorScheme.error),
                          ),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () =>
                                ref.invalidate(activeSubjectsProvider),
                            child: const Text('Tentar novamente'),
                          ),
                        ],
                      ),
                    ),
                  ),
                  archivedAsync.maybeWhen(
                    data: (archived) {
                      if (archived.isEmpty) return const SizedBox.shrink();
                      return Column(
                        children: [
                          const Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 6,
                            ),
                            child: Divider(),
                          ),
                          ListTile(
                            dense: true,
                            leading: Icon(
                              _showArchived
                                  ? LucideIcons.chevronDown
                                  : LucideIcons.chevronRight,
                              size: 16,
                            ),
                            title: Text(
                              'Arquivadas (${archived.length})',
                              style: theme.textTheme.labelMedium,
                            ),
                            onTap: () =>
                                setState(() => _showArchived = !_showArchived),
                          ),
                          if (_showArchived)
                            ...archived.map(
                              (s) => _buildTile(s, section, selectedSubjectId),
                            ),
                        ],
                      );
                    },
                    orElse: () => const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTile(
    SubjectEntity subject,
    WorkspaceSection section,
    String? selectedSubjectId,
  ) {
    return _SubjectSidebarTile(
      subject: subject,
      selected: section == WorkspaceSection.subject &&
          selectedSubjectId == subject.id,
      onSelect: () => _selectSection(WorkspaceSection.subject, subject.id),
      onNoteDropped: (noteId) => _moveNoteToSubject(noteId, subject),
      onAction: (action) => _handleSubjectAction(action, subject),
    );
  }

  void _selectSection(WorkspaceSection section, String? subjectId) {
    ref.read(workspaceSectionProvider.notifier).state = section;
    if (section == WorkspaceSection.subject ||
        section == WorkspaceSection.home ||
        section == WorkspaceSection.tutorial ||
        section == WorkspaceSection.trash ||
        ref.read(selectedSubjectIdProvider) != subjectId) {
      ref.read(selectedNoteIdProvider.notifier).state = null;
    }
    ref.read(selectedSubjectIdProvider.notifier).state = subjectId;
    widget.onSubjectSelected?.call();
  }

  Future<void> _moveNoteToSubject(String noteId, SubjectEntity target) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await ref
          .read(noteRepositoryProvider)
          .moveNote(noteId: noteId, targetSubjectId: target.id);
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Nota movida para "${target.name}".')),
      );
    } catch (e) {
      if (!mounted) return;
      messenger.showSnackBar(
        SnackBar(content: Text('Erro ao mover nota: $e')),
      );
    }
  }

  Future<void> _handleSubjectAction(
    String action,
    SubjectEntity subject,
  ) async {
    final repo = ref.read(subjectRepositoryProvider);
    final messenger = ScaffoldMessenger.of(context);
    try {
      switch (action) {
        case 'cover':
          await showSubjectCoverPickerSheet(context, ref, subject);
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
          if (ref.read(selectedSubjectIdProvider) == subject.id) {
            _selectSection(WorkspaceSection.allNotes, null);
          }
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

class _NavTile extends StatelessWidget {
  const _NavTile({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badgeCount = 0,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final int badgeCount;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
      child: ListTile(
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        selected: selected,
        selectedTileColor:
            theme.colorScheme.primaryContainer.withValues(alpha: 0.45),
        leading: Icon(icon, size: 17),
        title: Text(label, overflow: TextOverflow.ellipsis),
        trailing: badgeCount > 0
            ? Text(
                '$badgeCount',
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              )
            : null,
        onTap: onTap,
      ),
    );
  }
}

class _SubjectSidebarTile extends StatelessWidget {
  const _SubjectSidebarTile({
    required this.subject,
    required this.selected,
    required this.onSelect,
    required this.onNoteDropped,
    required this.onAction,
  });

  final SubjectEntity subject;
  final bool selected;
  final VoidCallback onSelect;
  final ValueChanged<String> onNoteDropped;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = SubjectPalette.parseHex(subject.colorHex);

    return DragTarget<String>(
      onAcceptWithDetails: (details) => onNoteDropped(details.data),
      builder: (context, candidateData, _) {
        final hovered = candidateData.isNotEmpty;
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
          child: Material(
            color: hovered
                ? color.withValues(alpha: 0.18)
                : selected
                    ? theme.colorScheme.primaryContainer.withValues(alpha: 0.45)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            child: ListTile(
              dense: true,
              contentPadding: const EdgeInsets.only(left: 12, right: 4),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: hovered
                    ? BorderSide(color: color, width: 1.5)
                    : BorderSide.none,
              ),
              leading: Icon(
                SubjectPalette.iconFor(subject.iconKey),
                size: 17,
                color: color,
              ),
              title: Text(
                subject.name,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('${subject.noteCount}', style: theme.textTheme.labelSmall),
                  PopupMenuButton<String>(
                    padding: EdgeInsets.zero,
                    iconSize: 16,
                    onSelected: onAction,
                    itemBuilder: (_) => [
                      const PopupMenuItem(
                        value: 'cover',
                        child: Text('Personalizar capa'),
                      ),
                      const PopupMenuItem(
                        value: 'edit',
                        child: Text('Renomear / Cor e ícone'),
                      ),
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
                        child: Text(
                          subject.isArchived ? 'Desarquivar' : 'Arquivar',
                        ),
                      ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Mover para lixeira'),
                      ),
                    ],
                  ),
                ],
              ),
              onTap: onSelect,
            ),
          ),
        );
      },
    );
  }
}
