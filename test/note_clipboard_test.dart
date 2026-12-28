import 'package:calendar_notes/note_clipboard.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('nested rich selection replaces only the selected text', () {
    const link = 'https://example.com/path?q=1#part';
    final list = [
      {'insert': 'Top'},
      {'insert': '\n', 'attributes': {'list': 'ordered'}},
      {'insert': 'Link', 'attributes': {'bold': true, 'link': link}},
      {'insert': '\n', 'attributes': {'list': 'ordered', 'indent': 1}},
      {'insert': 'Deep'},
      {'insert': '\n', 'attributes': {'list': 'ordered', 'indent': 2}},
    ];
    final source = Document.fromJson(list);
    final editor = QuillController(
      document: source,
      selection: TextSelection(baseOffset: 0, extentOffset: source.length - 1),
    );
    addTearDown(editor.dispose);
    final (text, data) = copyNoteSelection(editor)!;
    expect(text, 'Top\nLink\nDeep');
    final target = QuillController(
      document: Document.fromJson([{'insert': 'before OLD after\n'}]),
      selection: const TextSelection(baseOffset: 10, extentOffset: 7),
    );
    addTearDown(target.dispose);
    expect(pasteNoteSelection(target, text.replaceAll('\n', '\r\n'), data), isTrue);
    expect(target.document.toDelta().toJson(), [
      {'insert': 'before \nTop'},
      ...list.skip(1),
      {'insert': ' after\n'},
    ]);
    expect(pasteNoteSelection(target, 'other', data), isFalse);
  });
}
