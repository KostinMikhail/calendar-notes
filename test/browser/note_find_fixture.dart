// Standalone desktop-browser fixture. Builds with the same Quill paragraph
// painter as the calendar and needs no account or access to personal notes.
import 'dart:js_interop';

import 'package:calendar_notes/note_text_web.dart';
import 'package:calendar_notes/editor_utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';

@JS('noteState')
external set _noteState(JSFunction callback);

void main() {
  final reference = Uri.base.queryParameters.containsKey('reference');
  final controller = QuillController.basic()
    ..document = Document.fromJson([
      {'insert': 'Calendar '},
      {
        'insert': 'native',
        'attributes': {'bold': true},
      },
      {'insert': ' phrase\nW\nSeveral glyphs\n'},
    ]);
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
                textSpanBuilder:
                    (context, node, offset, text, style, recognizer) =>
                        reference ? defaultSpanBuilder(context, node, offset, text, style, recognizer) : browserNoteSpan(
                          context,
                          defaultSpanBuilder(
                            context,
                            node,
                            offset,
                            text,
                            style,
                            recognizer,
                          ),
                        ),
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
