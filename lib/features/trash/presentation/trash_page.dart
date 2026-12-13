import 'package:flutter/material.dart';

import 'trash_pane.dart';

/// Tela dedicada da Lixeira para dispositivos móveis (rota `/trash`).
class TrashPage extends StatelessWidget {
  const TrashPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Lixeira')),
      body: const SafeArea(child: TrashPane()),
    );
  }
}
