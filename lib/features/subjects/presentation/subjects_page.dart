import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../app/di/providers.dart';
import '../../notes/presentation/notes_providers.dart';
import '../domain/subject_entity.dart';
import 'subject_form_dialog.dart';
import 'subjects_home_pane.dart';

/// Página inicial de Matérias com capas (layout mobile/compacto).
class SubjectsPage extends ConsumerWidget {
  const SubjectsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final trashCount = ref.watch(trashCountProvider).valueOrNull ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Matérias', overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            visualDensity: VisualDensity.compact,
            tooltip: 'Tutorial',
            icon: const Icon(LucideIcons.circleHelp),
            onPressed: () => context.push('/tutorial'),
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
      body: SubjectsHomePane(
        showHeader: false,
        onOpenSubject: (subject) => _openSubject(ref, subject),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => showSubjectFormDialog(context),
        icon: const Icon(LucideIcons.plus),
        label: const Text('Nova matéria'),
      ),
    );
  }

  void _openSubject(WidgetRef ref, SubjectEntity subject) {
    ref.read(selectedSubjectIdProvider.notifier).state = subject.id;
    ref.read(workspaceSectionProvider.notifier).state =
        WorkspaceSection.subject;
    ref.read(selectedNoteIdProvider.notifier).state = null;
  }
}
