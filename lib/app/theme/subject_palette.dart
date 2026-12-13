import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Catálogo de cores e ícones acadêmicos disponíveis para Matérias e Tags.
abstract final class SubjectPalette {
  static const List<String> colorHexes = [
    '#4F46E5', // Índigo
    '#2563EB', // Azul
    '#0891B2', // Ciano
    '#059669', // Esmeralda
    '#65A30D', // Lima
    '#D97706', // Âmbar
    '#EA580C', // Laranja
    '#DC2626', // Vermelho
    '#DB2777', // Rosa
    '#7C3AED', // Violeta
    '#475569', // Ardósia
  ];

  static const Map<String, IconData> icons = {
    'book': LucideIcons.bookOpen,
    'calculator': LucideIcons.calculator,
    'atom': LucideIcons.atom,
    'flask': LucideIcons.flaskConical,
    'code': LucideIcons.code,
    'globe': LucideIcons.globe,
    'landmark': LucideIcons.landmark,
    'languages': LucideIcons.languages,
    'music': LucideIcons.music,
    'palette': LucideIcons.palette,
    'brain': LucideIcons.brain,
    'scale': LucideIcons.scale,
    'dna': LucideIcons.dna,
    'cpu': LucideIcons.cpu,
    'graduation': LucideIcons.graduationCap,
    'folder': LucideIcons.folder,
  };

  static Color parseHex(String hex) {
    final normalized = hex.replaceFirst('#', '').trim();
    if (normalized.length == 6) {
      return Color(int.parse('FF$normalized', radix: 16));
    }
    if (normalized.length == 8) {
      return Color(int.parse(normalized, radix: 16));
    }
    return const Color(0xFF4F46E5);
  }

  static IconData iconFor(String key) => icons[key] ?? LucideIcons.bookOpen;
}
