import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/layout/breakpoints.dart';
import '../../editor/presentation/editor_shortcuts.dart';

/// Página dedicada de Tutorial (usada via rota `/tutorial` no mobile).
class TutorialPage extends StatelessWidget {
  const TutorialPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tutorial rápido')),
      body: const TutorialPane(),
    );
  }
}

/// Guia visual simples e direto ensinando os principais recursos do aplicativo.
class TutorialPane extends StatelessWidget {
  const TutorialPane({super.key, this.leading});

  final Widget? leading;

  static const List<_TutorialStep> _steps = [
    _TutorialStep(
      icon: LucideIcons.bookOpen,
      color: Color(0xFF2563EB),
      title: '1. Matérias e Capas personalizadas',
      body:
          'Na Página Inicial você vê todas as suas matérias como cadernos. Por padrão, a capa mostra automaticamente a primeira nota criada. Abra o menu ⋮ da matéria e escolha "Personalizar capa" para desenhar sua própria capa ou escolher uma imagem.',
    ),
    _TutorialStep(
      icon: LucideIcons.layoutGrid,
      color: Color(0xFF7C3AED),
      title: '2. Central visual da matéria',
      body:
          'Clique em qualquer matéria para abrir a galeria com todas as suas notas em miniatura. Use o botão "+" para criar uma nova nota, "Foto" para já iniciar uma nota com imagem e "Selecionar" para mover, duplicar ou excluir várias notas de uma vez.',
    ),
    _TutorialStep(
      icon: LucideIcons.notebookText,
      color: Color(0xFF059669),
      title: '3. Modo caderno e múltiplas folhas',
      body:
          'Toque no ícone de Papel (Ctrl+Shift+P) para trocar a cor do fundo (branco papel, creme, escuro...) e o estilo (Pautado, Quadriculado ou Pontilhado). No modo Texto, cada linha e cada Enter acompanham exatamente as pautas. Use "+ Nova folha" no canto inferior esquerdo para adicionar mais páginas na mesma nota.',
    ),
    _TutorialStep(
      icon: LucideIcons.move,
      color: Color(0xFFD97706),
      title: '4. Imagens livres sobre a folha',
      body:
          'Cole imagens (Ctrl+V), arraste arquivos ou importe da galeria/câmera. No modo Mover (Alt+3), arraste a imagem livremente, redimensione pelos 4 cantos, gire pela alça inferior ou pelo botão 90° e adicione legendas pesquisáveis.',
    ),
    _TutorialStep(
      icon: LucideIcons.penTool,
      color: Color(0xFFDC2626),
      title: '5. Caneta, Balde e Formas Inteligentes',
      body:
          'No modo Caneta (Alt+2) você desenha por cima do texto e das imagens usando Caneta, Tinteiro, Lápis ou Marca-texto. Use o Balde (G) para preencher qualquer forma fechada, a Régua (R) para linhas exatas e segure a ponta parada (~0,5 s) para corrigir círculos, retângulos e retas automaticamente.',
    ),
    _TutorialStep(
      icon: LucideIcons.locateFixed,
      color: Color(0xFF0891B2),
      title: '6. Zoom, Centralizar e Gestos no Android',
      body:
          'Aumente ou diminua o zoom (25% a 400%) em qualquer modo pelos botões -/+, Ctrl+Scroll ou pinça com 2 dedos. Clique no ícone de mira (Alt+C) para centralizar a folha. No celular/tablet, toque com 2 dedos para desfazer e com 3 dedos para refazer.',
    ),
    _TutorialStep(
      icon: LucideIcons.hardDrive,
      color: Color(0xFF475569),
      title: '7. Offline-first, PDF, Backup e Nuvem opcional',
      body:
          'Tudo é salvo automaticamente no seu aparelho sem precisar de internet. Você pode exportar notas ou matérias inteiras em PDF/Markdown, gerar um arquivo .studybackup em Configurações e, se quiser, ativar a sincronização opcional via Supabase.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isCompact = Breakpoints.isCompact(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 36),
          children: [
            Row(
              children: [
                if (leading != null) ...[
                  leading!,
                  const SizedBox(width: 6),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Como usar o Caderno de Estudos',
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Guia rápido dos principais recursos do app no Desktop e Android.',
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (!isCompact) ...[
                  const SizedBox(width: 8),
                  FilledButton.tonalIcon(
                    onPressed: () => showEditorShortcutsDialog(context),
                    icon: const Icon(LucideIcons.keyboard, size: 16),
                    label: const Text('Atalhos (Ctrl+;)'),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),
            for (final step in _steps)
              Card(
                margin: const EdgeInsets.only(bottom: 12),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: step.color.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(step.icon, color: step.color, size: 22),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              step.title,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              step.body,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _TutorialStep {
  const _TutorialStep({
    required this.icon,
    required this.color,
    required this.title,
    required this.body,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String body;
}
