// Run with: flutter test --platform chrome test/browser/native_find_browser.dart
import 'package:calendar_notes/main.dart' show debugTemplatesEditor;
import 'package:calendar_notes/templates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Browser shortcuts stay unhandled with the editor focused', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [FlutterQuillLocalizations.delegate],
        home: Scaffold(
          body: debugTemplatesEditor(
            TemplateSettings.defaults,
            FirestoreTemplateStore(() => null),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final editor = tester.widget<QuillEditor>(find.byType(QuillEditor));
    editor.focusNode.requestFocus();
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    final handled = await tester.sendKeyDownEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(handled, isFalse);
    expect(editor.focusNode.hasFocus, isTrue);

    final before = editor.controller.document.toDelta().toJson();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    final inspectHandled = await tester.sendKeyDownEvent(
      LogicalKeyboardKey.keyC,
    );
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    expect(inspectHandled, isFalse);
    expect(editor.controller.document.toDelta().toJson(), before);

    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
