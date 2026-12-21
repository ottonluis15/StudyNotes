import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../application/stroke_smoothing.dart';
import '../../domain/ink_stroke.dart';
import '../../domain/note_page_config.dart';
import 'page_ink_layer.dart';

/// Barra de ferramentas de desenho estilo Procreate / Krita enxuta:
/// - Desktop: barra horizontal completa com pincéis, sliders de espessura e
///   opacidade, estabilizador, formas inteligentes e paleta.
/// - Mobile/Android: barra flutuante compacta na base (alcançável pelo polegar)
///   + BottomSheet de ajustes detalhados.
class InkFloatingToolbar extends StatelessWidget {
  const InkFloatingToolbar({
    super.key,
    required this.controller,
    required this.isCompact,
    required this.pageBounds,
    required this.onOpenPaperSettings,
    this.forceDesktopLayout = false,
    this.showPaperButton = true,
  });

  final PageInkController controller;
  final bool isCompact;
  final Size pageBounds;
  final VoidCallback onOpenPaperSettings;
  final bool forceDesktopLayout;
  final bool showPaperButton;

  static IconData iconForTool(PageInkTool tool) => switch (tool) {
        PageInkTool.pen => LucideIcons.penTool,
        PageInkTool.fountain => LucideIcons.feather,
        PageInkTool.pencil => LucideIcons.pencil,
        PageInkTool.marker => LucideIcons.highlighter,
        PageInkTool.fill => Icons.format_color_fill_rounded,
        PageInkTool.eraserStroke => LucideIcons.eraser,
        PageInkTool.eraserPrecision => Icons.auto_fix_high_outlined,
        PageInkTool.select => LucideIcons.lassoSelect,
        PageInkTool.ruler => LucideIcons.ruler,
      };

  static String tooltipForTool(PageInkTool tool) => switch (tool) {
        PageInkTool.pen => '${tool.label} (P)',
        PageInkTool.fountain => '${tool.label} (T)',
        PageInkTool.pencil => '${tool.label} (L)',
        PageInkTool.marker => '${tool.label} (M)',
        PageInkTool.fill => '${tool.label} (G)',
        PageInkTool.eraserStroke => '${tool.label} (E)',
        PageInkTool.eraserPrecision => '${tool.label} (E)',
        PageInkTool.select => '${tool.label} (S)',
        PageInkTool.ruler => '${tool.label} (R)',
      };

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => (!forceDesktopLayout && isCompact)
          ? _buildMobileBar(context)
          : _buildDesktopBar(context),
    );
  }

  Widget _buildDesktopBar(BuildContext context) {
    final theme = Theme.of(context);
    final borderSide = BorderSide(
      color: theme.colorScheme.outlineVariant.withValues(alpha: 0.45),
    );

    return Container(
      height: 50,
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        border: Border(bottom: borderSide),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [
          for (final tool in const [
            PageInkTool.pen,
            PageInkTool.fountain,
            PageInkTool.pencil,
            PageInkTool.marker,
            PageInkTool.fill,
            PageInkTool.eraserStroke,
            PageInkTool.eraserPrecision,
            PageInkTool.select,
            PageInkTool.ruler,
          ])
            _ToolBtn(
              tooltip: tooltipForTool(tool),
              icon: iconForTool(tool),
              selected: controller.tool == tool,
              onPressed: () => controller.setTool(tool),
            ),
          if (controller.tool == PageInkTool.select &&
              controller.selectedIds.isNotEmpty) ...[
            _ToolBtn(
              tooltip: 'Duplicar traços selecionados',
              icon: LucideIcons.copy,
              onPressed: () => controller.duplicateSelection(pageBounds),
            ),
            _ToolBtn(
              tooltip: 'Apagar traços selecionados',
              icon: LucideIcons.trash2,
              onPressed: controller.deleteSelection,
            ),
          ],
          if (controller.tool == PageInkTool.ruler) ...[
            const _DividerV(),
            for (final mode in RulerSnapMode.values)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
                child: ChoiceChip(
                  label: Text(mode.label),
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  selected: controller.rulerSnapMode == mode,
                  onSelected: (_) => controller.setRulerSnapMode(mode),
                ),
              ),
            if (controller.rulerSnapMode == RulerSnapMode.fixed) ...[
              for (final deg in const [0.0, 30.0, 45.0, 60.0, 90.0])
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 2, vertical: 8),
                  child: ChoiceChip(
                    label: Text('${deg.round()}°'),
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 2),
                    selected:
                        (controller.rulerFixedAngleDeg - deg).abs() < 0.01,
                    onSelected: (_) => controller.setRulerFixedAngleDeg(deg),
                  ),
                ),
              _ToolBtn(
                tooltip: 'Diminuir ângulo (-1°)',
                icon: LucideIcons.minus,
                onPressed: () => controller.setRulerFixedAngleDeg(
                  controller.rulerFixedAngleDeg - 1.0,
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: Text(
                    '${controller.rulerFixedAngleDeg.round()}°',
                    style: theme.textTheme.labelSmall?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              _ToolBtn(
                tooltip: 'Aumentar ângulo (+1°)',
                icon: LucideIcons.plus,
                onPressed: () => controller.setRulerFixedAngleDeg(
                  controller.rulerFixedAngleDeg + 1.0,
                ),
              ),
            ],
          ],
          const _DividerV(),
          // Paleta rápida de cores
          for (final entry in PageInkController.palette.entries)
            _ColorDot(
              argb: entry.key,
              tooltip: entry.value,
              selected: controller.color == entry.key,
              onTap: () => controller.setColor(entry.key),
            ),
          const _DividerV(),
          // Slider rápido de espessura (estilo Procreate)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.line_weight, size: 15),
              SizedBox(
                width: 96,
                child: Slider(
                  value: controller.width,
                  min: 1.5,
                  max: 24.0,
                  onChanged: controller.setWidth,
                ),
              ),
              Text(
                '${controller.width.toStringAsFixed(0)}px',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
          const SizedBox(width: 6),
          // Slider rápido de opacidade
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.opacity, size: 15),
              SizedBox(
                width: 82,
                child: Slider(
                  value: controller.opacity,
                  min: 0.15,
                  max: 1.0,
                  onChanged: controller.setOpacity,
                ),
              ),
              Text(
                '${(controller.opacity * 100).round()}%',
                style: theme.textTheme.labelSmall,
              ),
            ],
          ),
          const _DividerV(),
          PopupMenuButton<StrokeStabilizerLevel>(
            tooltip: 'Estabilizador de traço (${controller.stabilizer.label})',
            initialValue: controller.stabilizer,
            onSelected: controller.setStabilizer,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    LucideIcons.waves,
                    size: 16,
                    color: controller.stabilizer == StrokeStabilizerLevel.off
                        ? theme.colorScheme.onSurfaceVariant
                        : theme.colorScheme.primary,
                  ),
                  const SizedBox(width: 4),
                  Text(
                    controller.stabilizer.label,
                    style: theme.textTheme.labelSmall,
                  ),
                ],
              ),
            ),
            itemBuilder: (_) => [
              for (final level in StrokeStabilizerLevel.values)
                PopupMenuItem(
                  value: level,
                  child: Text('Estabilizador: ${level.label}'),
                ),
            ],
          ),
          _ToolBtn(
            tooltip: controller.quickShapeEnabled
                ? 'Formas inteligentes ativas (segure ao terminar o traço)'
                : 'Ativar formas inteligentes',
            icon: LucideIcons.shapes,
            selected: controller.quickShapeEnabled,
            onPressed: () =>
                controller.setQuickShapeEnabled(!controller.quickShapeEnabled),
          ),
          if (showPaperButton)
            _ToolBtn(
              tooltip: 'Papel e cor de fundo',
              icon: LucideIcons.notebookText,
              onPressed: onOpenPaperSettings,
            ),
          const _DividerV(),
          _ToolBtn(
            tooltip: 'Desfazer traço (Ctrl+Z)',
            icon: LucideIcons.undo2,
            onPressed: controller.canUndo ? controller.undo : null,
          ),
          _ToolBtn(
            tooltip: 'Refazer traço (Ctrl+Y)',
            icon: LucideIcons.redo2,
            onPressed: controller.canRedo ? controller.redo : null,
          ),
          _ToolBtn(
            tooltip: 'Limpar tinta da folha',
            icon: LucideIcons.layers2,
            onPressed: controller.strokes.isNotEmpty
                ? () => _confirmClear(context)
                : null,
          ),
        ],
      ),
    );
  }

  Widget _buildMobileBar(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: theme.colorScheme.surface,
          border: Border(
            top: BorderSide(
              color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              // Botão de pincel ativo: abre o painel estilo Procreate (pincéis + sliders)
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                ),
                onPressed: () => _openMobileBrushSheet(context),
                icon: Icon(iconForTool(controller.tool), size: 17),
                label: Text('${controller.width.round()}px'),
              ),
              const SizedBox(width: 4),
              _ToolBtn(
                tooltip: 'Marca-texto',
                icon: LucideIcons.highlighter,
                selected: controller.tool == PageInkTool.marker,
                onPressed: () => controller.setTool(PageInkTool.marker),
              ),
              _ToolBtn(
                tooltip: 'Balde (preencher forma)',
                icon: Icons.format_color_fill_rounded,
                selected: controller.tool == PageInkTool.fill,
                onPressed: () => controller.setTool(PageInkTool.fill),
              ),
              _ToolBtn(
                tooltip: 'Borracha',
                icon: LucideIcons.eraser,
                selected: controller.tool.isEraser,
                onPressed: () => controller.setTool(
                  controller.tool == PageInkTool.eraserStroke
                      ? PageInkTool.eraserPrecision
                      : PageInkTool.eraserStroke,
                ),
              ),
              _ToolBtn(
                tooltip: 'Selecionar traços',
                icon: LucideIcons.lassoSelect,
                selected: controller.tool == PageInkTool.select,
                onPressed: () => controller.setTool(PageInkTool.select),
              ),
              _ToolBtn(
                tooltip: 'Régua',
                icon: LucideIcons.ruler,
                selected: controller.tool == PageInkTool.ruler,
                onPressed: () => controller.setTool(PageInkTool.ruler),
              ),
              _ColorDot(
                argb: controller.color,
                tooltip: 'Escolher cor',
                selected: true,
                onTap: () => _openMobileBrushSheet(context),
              ),
              _ToolBtn(
                tooltip: 'Desfazer (ou toque com 2 dedos)',
                icon: LucideIcons.undo2,
                onPressed: controller.canUndo ? controller.undo : null,
              ),
              _ToolBtn(
                tooltip: 'Refazer (ou toque com 3 dedos)',
                icon: LucideIcons.redo2,
                onPressed: controller.canRedo ? controller.redo : null,
              ),
              _ToolBtn(
                tooltip: controller.drawWithFinger
                    ? 'Desenhar com o dedo ativo'
                    : 'Somente caneta stylus',
                icon: controller.drawWithFinger
                    ? Icons.touch_app
                    : Icons.do_not_touch_outlined,
                selected: controller.drawWithFinger,
                onPressed: () =>
                    controller.setDrawWithFinger(!controller.drawWithFinger),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openMobileBrushSheet(BuildContext context) async {
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => ListenableBuilder(
        listenable: controller,
        builder: (ctx, _) {
          final theme = Theme.of(ctx);
          return SafeArea(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
              ),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(
                  'Pincéis e ferramentas',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final tool in PageInkTool.values)
                      ChoiceChip(
                        avatar: Icon(iconForTool(tool), size: 16),
                        label: Text(tool.label),
                        selected: controller.tool == tool,
                        onSelected: (_) => controller.setTool(tool),
                      ),
                  ],
                ),
                if (controller.tool == PageInkTool.ruler) ...[
                  const SizedBox(height: 12),
                  Text('Encaixe da régua', style: theme.textTheme.labelLarge),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final mode in RulerSnapMode.values)
                        ChoiceChip(
                          label: Text(mode.label),
                          selected: controller.rulerSnapMode == mode,
                          onSelected: (_) => controller.setRulerSnapMode(mode),
                        ),
                    ],
                  ),
                  if (controller.rulerSnapMode == RulerSnapMode.fixed) ...[
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        for (final deg in const [0.0, 30.0, 45.0, 60.0, 90.0])
                          ChoiceChip(
                            label: Text('${deg.round()}°'),
                            visualDensity: VisualDensity.compact,
                            selected:
                                (controller.rulerFixedAngleDeg - deg).abs() <
                                    0.01,
                            onSelected: (_) =>
                                controller.setRulerFixedAngleDeg(deg),
                          ),
                      ],
                    ),
                    Row(
                      children: [
                        const Text('Ângulo fixo'),
                        Expanded(
                          child: Slider(
                            value: controller.rulerFixedAngleDeg
                                .clamp(-180.0, 180.0),
                            min: -180.0,
                            max: 180.0,
                            divisions: 360,
                            onChanged: (v) => controller
                                .setRulerFixedAngleDeg(v.roundToDouble()),
                          ),
                        ),
                        Text('${controller.rulerFixedAngleDeg.round()}°'),
                      ],
                    ),
                  ],
                ],
                const SizedBox(height: 14),
                Text('Cor', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final entry in PageInkController.palette.entries)
                      _ColorDot(
                        argb: entry.key,
                        tooltip: entry.value,
                        size: 28,
                        selected: controller.color == entry.key,
                        onTap: () => controller.setColor(entry.key),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('Espessura'),
                    Expanded(
                      child: Slider(
                        value: controller.width,
                        min: 1.5,
                        max: 24.0,
                        onChanged: controller.setWidth,
                      ),
                    ),
                    Text('${controller.width.round()} px'),
                  ],
                ),
                Row(
                  children: [
                    const Text('Opacidade'),
                    Expanded(
                      child: Slider(
                        value: controller.opacity,
                        min: 0.15,
                        max: 1.0,
                        onChanged: controller.setOpacity,
                      ),
                    ),
                    Text('${(controller.opacity * 100).round()}%'),
                  ],
                ),
                const SizedBox(height: 8),
                Text('Estabilizador', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<StrokeStabilizerLevel>(
                    segments: [
                      for (final level in StrokeStabilizerLevel.values)
                        ButtonSegment(
                          value: level,
                          label: Text(
                            level.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    selected: {controller.stabilizer},
                    onSelectionChanged: (v) =>
                        controller.setStabilizer(v.first),
                  ),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Formas inteligentes'),
                  subtitle: const Text(
                    'Segure a ponta parada para endireitar retas, triângulos, círculos e retângulos.',
                  ),
                  value: controller.quickShapeEnabled,
                  onChanged: controller.setQuickShapeEnabled,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Desenhar com o dedo'),
                  subtitle: const Text(
                    'Desative ao usar S-Pen/Stylus para rolar a folha com 1 dedo.',
                  ),
                  value: controller.drawWithFinger,
                  onChanged: controller.setDrawWithFinger,
                ),
              ],
            ),
          ),
        ),
      );
        },
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Limpar desenhos da folha?'),
        content: const Text(
          'Remove todos os traços desenhados sobre esta nota (você ainda poderá desfazer).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Limpar'),
          ),
        ],
      ),
    );
    if (ok == true) controller.clearAll();
  }
}

/// Abre o seletor de cor de fundo, estilo de papel (liso, pautado + margem,
/// quadriculado, pontilhado), espaçamento das linhas e expansão da folha.
Future<void> showPaperSettingsSheet(
  BuildContext context, {
  required NotePageConfig current,
  required ValueChanged<NotePageConfig> onChanged,
  required VoidCallback onAddPageSpace,
}) async {
  var state = current;
  await showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, refresh) {
        final theme = Theme.of(ctx);
        void update(NotePageConfig next) {
          refresh(() => state = next);
          onChanged(next);
        }

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(ctx).height * 0.85,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Text(
                  'Papel e cor de fundo da folha',
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
                const SizedBox(height: 12),
                Text('Cor de fundo', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in PageBackgroundPreset.presets)
                      ChoiceChip(
                        avatar: preset.argb == null
                            ? const Icon(LucideIcons.sunMoon, size: 16)
                            : Container(
                                width: 16,
                                height: 16,
                                decoration: BoxDecoration(
                                  color: Color(preset.argb!),
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: theme.colorScheme.outline,
                                  ),
                                ),
                              ),
                        label: Text(preset.label),
                        selected: preset.argb == null
                            ? state.followTheme
                            : (!state.followTheme &&
                                state.backgroundColorArgb == preset.argb),
                        onSelected: (_) {
                          if (preset.argb == null) {
                            update(state.copyWith(followTheme: true));
                          } else {
                            update(
                              state.copyWith(
                                followTheme: false,
                                backgroundColorArgb: preset.argb,
                              ),
                            );
                          }
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                Text('Orientação da folha', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                SegmentedButton<PageOrientation>(
                  segments: const [
                    ButtonSegment(
                      value: PageOrientation.portrait,
                      label: Text('Retrato'),
                      icon: Icon(LucideIcons.rectangleVertical, size: 15),
                    ),
                    ButtonSegment(
                      value: PageOrientation.landscape,
                      label: Text('Paisagem'),
                      icon: Icon(LucideIcons.rectangleHorizontal, size: 15),
                    ),
                  ],
                  selected: {state.orientation},
                  onSelectionChanged: (v) =>
                      update(state.withOrientation(v.first)),
                ),
                const SizedBox(height: 16),
                Text('Estilo da folha', style: theme.textTheme.labelLarge),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final style in DrawingPaperStyle.values)
                      ChoiceChip(
                        label: Text(style.label),
                        selected: state.paper == style,
                        onSelected: (_) => update(state.copyWith(paper: style)),
                      ),
                  ],
                ),
                if (state.paper != DrawingPaperStyle.blank) ...[
                  const SizedBox(height: 14),
                  Text(
                    'Espaçamento das linhas',
                    style: theme.textTheme.labelLarge,
                  ),
                  const SizedBox(height: 8),
                  SegmentedButton<double>(
                    segments: const [
                      ButtonSegment(value: 24.0, label: Text('Estreito')),
                      ButtonSegment(value: 32.0, label: Text('Padrão')),
                      ButtonSegment(value: 40.0, label: Text('Largo')),
                    ],
                    selected: {
                      state.lineSpacing <= 26
                          ? 24.0
                          : state.lineSpacing >= 38
                              ? 40.0
                              : 32.0,
                    },
                    onSelectionChanged: (v) =>
                        update(state.copyWith(lineSpacing: v.first)),
                  ),
                ],
                if (state.paper == DrawingPaperStyle.lined)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Linha vertical de margem'),
                    subtitle: const Text('Visual clássico de caderno escolar.'),
                    value: state.showMarginLine,
                    onChanged: (v) =>
                        update(state.copyWith(showMarginLine: v)),
                  ),
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: () {
                    onAddPageSpace();
                    Navigator.of(ctx).pop();
                  },
                  icon: const Icon(LucideIcons.arrowDownToLine, size: 16),
                  label: const Text('Adicionar mais espaço no fim da folha'),
                ),
              ],
            ),
          ),
        ),
      );
      },
    ),
  );
}

class _ToolBtn extends StatelessWidget {
  const _ToolBtn({
    required this.tooltip,
    required this.icon,
    required this.onPressed,
    this.selected = false,
  });

  final String tooltip;
  final IconData icon;
  final VoidCallback? onPressed;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      isSelected: selected,
      visualDensity: VisualDensity.compact,
      style: selected
          ? IconButton.styleFrom(
              backgroundColor: scheme.primaryContainer,
              foregroundColor: scheme.onPrimaryContainer,
            )
          : null,
      icon: Icon(icon, size: 18),
      onPressed: onPressed,
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({
    required this.argb,
    required this.tooltip,
    required this.selected,
    required this.onTap,
    this.size = 20,
  });

  final int argb;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Container(
            width: size,
            height: size,
            decoration: BoxDecoration(
              color: Color(argb),
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 2.6 : 1.2,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DividerV extends StatelessWidget {
  const _DividerV();

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        child: VerticalDivider(
          width: 1,
          color: Theme.of(context).colorScheme.outlineVariant,
        ),
      );
}
