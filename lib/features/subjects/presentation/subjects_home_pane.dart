import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../../app/theme/subject_palette.dart';
import '../../../core/widgets/empty_state.dart';
import '../../editor/export/export_actions.dart';
import '../../editor/export/export_note.dart';
import '../domain/subject_entity.dart';
import 'cover_drawing_dialog.dart';
import 'subject_cover_preview.dart';
import 'subject_form_dialog.dart';
import 'subjects_providers.dart';

/// Página Inicial de Matérias com capas visuais (capa padrão = miniatura da 1ª
/// nota criada; capa personalizada = imagem ou desenho feito no app).
/// Reutilizada no Desktop/Tablet e no Mobile/Android.
class SubjectsHomePane extends ConsumerStatefulWidget {
  const SubjectsHomePane({
    super.key,
    required this.onOpenSubject,
    this.leading,
    this.onOpenSearch,
    this.onOpenTutorial,
    this.showHeader = true,
  });

  final ValueChanged<SubjectEntity> onOpenSubject;
  final Widget? leading;
  final VoidCallback? onOpenSearch;
  final VoidCallback? onOpenTutorial;
  final bool showHeader;

  @override
  ConsumerState<SubjectsHomePane> createState() => _SubjectsHomePaneState();
}

class _SubjectsHomePaneState extends ConsumerState<SubjectsHomePane> {
  bool _showArchived = false;
  bool _gridMode = true;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final subjectsAsync = _showArchived
        ? ref.watch(archivedSubjectsProvider)
        : ref.watch(activeSubjectsProvider);

    return Column(
      children: [
        if (widget.showHeader)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
            child: Row(
              children: [
                if (widget.leading != null) ...[
                  widget.leading!,
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Início · Matérias',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      Text(
                        'Toque em uma matéria para abrir a central de notas',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.onOpenTutorial != null)
                  IconButton(
                    tooltip: 'Tutorial de uso',
                    icon: const Icon(LucideIcons.circleHelp, size: 20),
                    onPressed: widget.onOpenTutorial,
                  ),
                if (widget.onOpenSearch != null)
                  IconButton(
                    tooltip: 'Busca rápida (Ctrl+K)',
                    icon: const Icon(LucideIcons.search, size: 20),
                    onPressed: widget.onOpenSearch,
                  ),
                IconButton(
                  tooltip: _gridMode ? 'Ver em lista' : 'Ver em grade',
                  icon: Icon(
                    _gridMode ? LucideIcons.list : LucideIcons.layoutGrid,
                    size: 20,
                  ),
                  onPressed: () => setState(() => _gridMode = !_gridMode),
                ),
                const SizedBox(width: 4),
                FilledButton.icon(
                  onPressed: () async {
                    final created = await showSubjectFormDialog(context);
                    if (created != null && mounted) {
                      widget.onOpenSubject(created);
                    }
                  },
                  icon: const Icon(LucideIcons.plus, size: 16),
                  label: const Text('Nova matéria'),
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
          child: Row(
            children: [
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: SegmentedButton<bool>(
                      segments: const [
                        ButtonSegment(
                          value: false,
                          label: Text('Ativas'),
                          icon: Icon(LucideIcons.folderOpen, size: 15),
                        ),
                        ButtonSegment(
                          value: true,
                          label: Text('Arquivadas'),
                          icon: Icon(LucideIcons.archive, size: 15),
                        ),
                      ],
                      selected: {_showArchived},
                      onSelectionChanged: (v) =>
                          setState(() => _showArchived = v.first),
                    ),
                  ),
                ),
              ),
              if (!widget.showHeader) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: _gridMode ? 'Ver em lista' : 'Ver em grade',
                  icon: Icon(
                    _gridMode ? LucideIcons.list : LucideIcons.layoutGrid,
                    size: 19,
                  ),
                  onPressed: () => setState(() => _gridMode = !_gridMode),
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: subjectsAsync.when(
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
                      : 'Crie matérias para organizar seus cadernos, capas e notas.',
                  actionLabel: _showArchived ? null : 'Criar primeira matéria',
                  onAction: _showArchived
                      ? null
                      : () async {
                          final created = await showSubjectFormDialog(context);
                          if (created != null && mounted) {
                            widget.onOpenSubject(created);
                          }
                        },
                );
              }

              if (!_gridMode) {
                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 88),
                  itemCount: subjects.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _SubjectListRow(
                    subject: subjects[i],
                    onTap: () => widget.onOpenSubject(subjects[i]),
                    onAction: (a) => unawaited(_handleAction(a, subjects[i])),
                  ),
                );
              }

              final scaler = MediaQuery.textScalerOf(context);
              final titleStyle = theme.textTheme.titleSmall!;
              final captionStyle = theme.textTheme.bodySmall!;
              final textBlockHeight =
                  scaler.scale(titleStyle.fontSize ?? 14) * 3.0 +
                      scaler.scale(captionStyle.fontSize ?? 12) * 1.6 +
                      22;

              return LayoutBuilder(
                builder: (context, constraints) {
                  final w = constraints.maxWidth;
                  final cols = w >= 1100
                      ? 5
                      : w >= 840
                          ? 4
                          : w >= 540
                              ? 3
                              : w >= 128 + 12 * scaler.scale(16)
                                  ? 2
                                  : 1;
                  final tileW = (w - 32 - (cols - 1) * 16) / cols;
                  final coverH = (tileW * 1.24).clamp(130.0, 260.0);

                  return GridView.builder(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 88),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      crossAxisSpacing: 16,
                      mainAxisSpacing: 18,
                      mainAxisExtent: coverH + textBlockHeight,
                    ),
                    itemCount: subjects.length,
                    itemBuilder: (_, i) => _SubjectCoverCard(
                      subject: subjects[i],
                      coverHeight: coverH,
                      onTap: () => widget.onOpenSubject(subjects[i]),
                      onAction: (a) => unawaited(_handleAction(a, subjects[i])),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _handleAction(String action, SubjectEntity subject) async {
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

class _SubjectCoverCard extends StatelessWidget {
  const _SubjectCoverCard({
    required this.subject,
    required this.coverHeight,
    required this.onTap,
    required this.onAction,
  });

  final SubjectEntity subject;
  final double coverHeight;
  final VoidCallback onTap;
  final ValueChanged<String> onAction;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final date =
        DateFormat('dd/MM', 'pt_BR').format(subject.updatedAt.toLocal());

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: coverHeight,
            child: Stack(
              children: [
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(
                            alpha: theme.brightness == Brightness.dark
                                ? 0.35
                                : 0.14,
                          ),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: SubjectCoverPreview(subject: subject),
                  ),
                ),
                Positioned(
                  top: 6,
                  right: 6,
                  child: Material(
                    color: theme.colorScheme.surface.withValues(alpha: 0.88),
                    shape: const CircleBorder(),
                    child: _SubjectCoverMenu(
                      isArchived: subject.isArchived,
                      onSelected: onAction,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            subject.name,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            '${subject.noteCount} ${subject.noteCount == 1 ? 'nota' : 'notas'} · $date',
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}

class _SubjectListRow extends StatelessWidget {
  const _SubjectListRow({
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
        leading: SizedBox(
          width: 42,
          height: 52,
          child: SubjectCoverPreview(subject: subject, borderRadius: 6),
        ),
        title: Text(
          subject.name,
          style: const TextStyle(fontWeight: FontWeight.w600),
        ),
        subtitle: Text(
          '${subject.noteCount} ${subject.noteCount == 1 ? 'nota' : 'notas'}',
          style: TextStyle(color: color),
        ),
        trailing: _SubjectCoverMenu(
          isArchived: subject.isArchived,
          onSelected: onAction,
        ),
        onTap: onTap,
      ),
    );
  }
}

class _SubjectCoverMenu extends StatelessWidget {
  const _SubjectCoverMenu({
    required this.isArchived,
    required this.onSelected,
  });

  final bool isArchived;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<String>(
      padding: EdgeInsets.zero,
      iconSize: 18,
      tooltip: 'Opções da matéria',
      onSelected: onSelected,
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
          child: Text(isArchived ? 'Desarquivar' : 'Arquivar'),
        ),
        const PopupMenuItem(
          value: 'delete',
          child: Text('Mover para lixeira'),
        ),
      ],
    );
  }
}
