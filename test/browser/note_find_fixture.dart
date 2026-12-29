// Standalone desktop-browser fixture. Builds with the same Quill paragraph
// painter as the calendar and needs no account or access to personal notes.
import 'dart:js_interop';

import 'package:calendar_notes/note_text_web.dart';
import 'package:calendar_notes/editor_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';

@JS('placeCaret')
external set _placeCaret(JSFunction callback);

@JS('noteState')
external set _noteState(JSFunction callback);

void main() {
  final reference = Uri.base.queryParameters.containsKey('reference');
  final controller = QuillController.basic()
    ..document = Document.fromJson(Uri.base.queryParameters.containsKey('styled') ? [
      {'insert': 'Alpha', 'attributes': {'bold': true}},
      {'insert': '\n', 'attributes': {'list': 'ordered'}},
      {'insert': 'Bravo', 'attributes': {'italic': true}},
      {'insert': '\n', 'attributes': {'list': 'ordered', 'indent': 1}},
      {'insert': 'Gamma', 'attributes': {'underline': true}},
      {'insert': '\n', 'attributes': {'list': 'bullet'}},
      {'insert': 'Delta', 'attributes': {'link': 'https://example.org/'}},
      {'insert': '\n', 'attributes': {'list': 'bullet', 'indent': 2}},
      {'insert': 'Existing paragraph. ' * 250 + '\n'},
    ] : [
      {'insert': 'Calendar '},
      {
        'insert': 'native',
        'attributes': {'bold': true},
      },
      {'insert': ' phrase\nW\nSeveral glyphs\n'},
    ]);
  _placeCaret = ((int offset) {
    controller.updateSelection(
      TextSelection.collapsed(offset: offset), ChangeSource.local,
    );
  }).toJS;
  _noteState = (() => [
    controller.document.toPlainText(),
    controller.selection.extentOffset,
  ].jsify()).toJS;
  final scroll = ScrollController();
  runApp(
    MaterialApp(
      localizationsDelegates: const [FlutterQuillLocalizations.delegate],
      home: Scaffold(
        body: Padding(
          padding: const EdgeInsets.all(24),
          child: browserNoteText(
            QuillEditor(
              controller: controller,
              focusNode: FocusNode(),
              scrollController: scroll,
              config: QuillEditorConfig(
                // Same Quill hook used by the production editor.
                // ignore: experimental_member_use
                onKeyPressed: (event, _) => isEditorBrowserShortcut(event)
                    ? KeyEventResult.skipRemainingHandlers
                    : null,
                textSpanBuilder: (context, node, offset, text, style, recognizer) {
                  final span = defaultSpanBuilder(
                    context, node, offset, text, style, recognizer,
                  );
                  return reference ? span : browserNoteSpan(context, span);
                },
              ),
            ),
            controller,
            scroll,
            true,
          ),
        ),
      ),
    ),
  );
}
