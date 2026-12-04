import 'package:calendar_notes/main.dart' show debugTemplatesEditor;
import 'package:calendar_notes/templates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Ctrl+Z and the toolbar share the active document history', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
      localizationsDelegates: const [FlutterQuillLocalizations.delegate],
      home: Scaffold(body: debugTemplatesEditor(
        TemplateSettings(weekdays: {
          for (int day = 1; day <= 7; day++) day: '[{"insert":"\\n"}]',
        }),
        FirestoreTemplateStore(() => null),
      )),
    ));
    await tester.pumpAndSettle();
    final editor = tester.widget<QuillEditor>(find.byType(QuillEditor));
    final controller = editor.controller;
    final button = find.byWidgetPredicate((w) =>
        w is IconButton && w.tooltip == 'Вернуть отменённое действие');
    bool enabled() => tester.widget<IconButton>(button).onPressed != null;
    String text() => controller.document.toPlainText();
    Future<void> undo() async {
      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
    }

    Future<void> type(String value) async {
      tester.testTextInput.updateEditingValue(TextEditingValue(
        text: '$value\n',
        selection: TextSelection.collapsed(offset: value.length),
      ));
      await tester.pump();
    }

    Future<void> redo() async {
      expect(enabled(), isTrue);
      await tester.tap(button);
      await tester.pump();
      expect(editor.focusNode.hasFocus, isTrue);
    }

    expect(enabled(), isFalse);
    editor.focusNode.requestFocus();
    await tester.pump();
    controller.formatSelection(Attribute.bold);
    await type('Первая фраза');
    final formatted = controller.document.toDelta().toJson();
    expect(formatted.first['attributes'], containsPair('bold', true));
    await undo();
    expect(text(), '\n');
    await redo();
    expect(controller.document.toDelta().toJson(), formatted);
    expect(controller.selection.extentOffset, 'Первая фраза'.length);
    expect(enabled(), isFalse);

    // Replaying history ends Quill's typing group. This is a distinct edit.
    await type('Первая фраза!');
    await undo();
    await undo();
    expect(text(), '\n');
    await redo();
    expect(text(), 'Первая фраза\n');
    await redo();
    expect(text(), 'Первая фраза!\n');
    expect(enabled(), isFalse);

    await undo();
    await type('Первая фраза?');
    expect(enabled(), isFalse);
    await undo();
    expect(enabled(), isTrue);
    controller.document = Document();
    await tester.pump();
    expect(enabled(), isFalse);
    expect(text(), '\n');

    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
