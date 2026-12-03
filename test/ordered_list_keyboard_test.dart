import 'dart:convert';

import 'package:calendar_notes/main.dart' show debugTemplatesEditor;
import 'package:calendar_notes/templates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

class _TemplateStore extends TemplateStore {
  @override
  Future<TemplateSettings> load() async => TemplateSettings.defaults;

  @override
  Future<void> save(TemplateSettings settings) async {}
}

void main() {
  testWidgets('Enter and each Tab change an ordered list by one level', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final doc = jsonEncode([
      {'insert': 'Первый'},
      {
        'insert': '\n',
        'attributes': {'list': 'ordered'},
      },
    ]);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: Scaffold(
          body: debugTemplatesEditor(
            TemplateSettings(
              weekdays: {for (var day = 1; day <= 7; day++) day: doc},
            ),
            _TemplateStore(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final editor = tester.widget<QuillEditor>(find.byType(QuillEditor));
    final controller = editor.controller;
    editor.focusNode.requestFocus();
    controller.updateSelection(
      const TextSelection.collapsed(offset: 6),
      ChangeSource.local,
    );
    await tester.pump();
    expect(find.text('1.'), findsOneWidget);

    const caret = TextSelection.collapsed(offset: 7);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    // The platform text input sends the newline for an ordinary Enter.
    tester.testTextInput.updateEditingValue(
      const TextEditingValue(text: 'Первый\n\n', selection: caret),
    );
    await tester.pump();
    expect(controller.document.toPlainText(), 'Первый\n\n');
    expect(controller.selection, caret);

    void expectLevel(int indent, String marker) {
      final op = controller.document.toDelta().toJson().last;
      final attrs = op['attributes'] as Map?;
      expect(attrs?['list'], 'ordered');
      expect(attrs?['indent'] ?? 0, indent);
      expect(find.text(marker), findsOneWidget);
      expect(controller.selection, caret);
      expect(editor.focusNode.hasFocus, isTrue);
    }

    expectLevel(0, '2.');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expectLevel(1, 'a.');
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expectLevel(1, 'a.');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.tab);

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expectLevel(2, 'i.');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pump();
    expectLevel(1, 'a.');

    // Quill defers scrolling the caret while the web keyboard opens.
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
