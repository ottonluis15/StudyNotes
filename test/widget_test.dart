import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:study_notes/features/subjects/presentation/subject_form_dialog.dart';

void main() {
  testWidgets('Exige um nome para criar uma matéria', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSubjectFormDialog(context),
                child: const Text('Adicionar matéria'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Adicionar matéria'));
    await tester.pumpAndSettle();
    expect(find.text('Nova matéria'), findsOneWidget);

    await tester.tap(find.text('Criar'));
    await tester.pump();
    expect(find.text('Informe o nome da matéria.'), findsOneWidget);
  });
}
