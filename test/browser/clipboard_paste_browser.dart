// Run with: flutter test --platform chrome test/browser/clipboard_paste_browser.dart
import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:typed_data';

import 'package:calendar_notes/dividers.dart';
import 'package:calendar_notes/images.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_test/flutter_test.dart';

@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external bool dispatchEvent(_PasteEvent event);
}

@JS('ClipboardEvent')
extension type _PasteEvent._(JSObject _) implements JSObject {
  external factory _PasteEvent(String type, JSObject init);
}

@JS('DataTransfer')
extension type _DataTransfer._(JSObject _) implements JSObject {
  external factory _DataTransfer();
  external _Items get items;
  external void setData(String mime, String text);
}

extension type _Items(JSObject _) implements JSObject {
  external void add(_File file);
}

@JS('File')
extension type _File._(JSObject _) implements JSObject {
  external factory _File(JSArray<JSAny> parts, String name, JSObject options);
}

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);
const _imageId = 'testImage123';

bool _paste({bool image = false, String? text, String? html}) {
  final transfer = _DataTransfer();
  if (image) {
    transfer.items.add(
      _File(
        [_png.toJS].toJS,
        'screenshot.png',
        {'type': 'image/png'}.jsify() as JSObject,
      ),
    );
  }
  if (text != null) transfer.setData('text/plain', text);
  if (html != null) transfer.setData('text/html', html);
  return _document.dispatchEvent(
    _PasteEvent(
      'paste',
      {'clipboardData': transfer, 'bubbles': true, 'cancelable': true}.jsify()
          as JSObject,
    ),
  );
}

class _ImageSource implements ImageSource {
  _ImageSource(this.images);
  final Map<String, EncodedImage> images;

  @override
  Future<LoadedImage> load(String id) async => images.containsKey(id)
      ? LoadedImage(ImageLoadState.ok, images[id])
      : const LoadedImage(ImageLoadState.missing);
}

void main() {
  late QuillController editor;
  late bool active;
  late int session;
  late Future<void> insertion;

  setUp(() {
    editor = QuillController(
      document: Document.fromJson([
        {'insert': 'Исходный текст\n'},
      ]),
      selection: const TextSelection(baseOffset: 0, extentOffset: 8),
      config: kEditorControllerConfig,
    );
    active = true;
    session = 0;
  });

  tearDown(() {
    onNotePaste(null, null, null);
    editor.dispose();
  });

  void listen(Future<String> Function(Uint8List data, String type) upload) {
    onNotePaste(() => active, (reader) {
      final originalSession = session;
      insertion = attachNoteImage(
        controller: editor,
        isCurrent: () => originalSession == session,
        upload: () async {
          final (data, mime) = await reader;
          return upload(data, mime);
        },
      ).then((_) {});
    }, (text, _) => pasteNotePlainText(editor, text));
  }

  testWidgets('image with text and HTML is attached once and survives reopen', (
    tester,
  ) async {
    final images = <String, EncodedImage>{};
    var uploads = 0;
    listen((bytes, mime) async {
      uploads++;
      expect(bytes, _png);
      expect(mime, 'image/png');
      images[_imageId] = EncodedImage(
        bytes: bytes,
        mime: mime,
        width: 1,
        height: 1,
      );
      return _imageId;
    });

    await tester.runAsync(() async {
      expect(
        _paste(image: true, text: 'alt', html: '<img alt="alt">'),
        isFalse,
      );
      await insertion;
    });
    expect(uploads, 1);
    final saved = jsonEncode(editor.document.toDelta().toJson());
    expect(imageIdsInDelta(saved), {_imageId});
    expect(editor.document.toPlainText(), contains('Исходный текст'));
    expect(editor.document.toPlainText(), isNot(contains('alt')));

    final focus = FocusNode();
    final scroll = ScrollController();
    Future<void> showPreview() async {
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: const [FlutterQuillLocalizations.delegate],
          home: Scaffold(
            body: QuillEditor(
              controller: editor,
              focusNode: focus,
              scrollController: scroll,
              config: QuillEditorConfig(
                embedBuilders: [ImageEmbedBuilder(_ImageSource(images))],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Image), findsOneWidget);
    }

    await showPreview();
    await tester.pumpWidget(const SizedBox.shrink());
    editor.document = Document.fromJson(jsonDecode(saved) as List);
    await showPreview();
    await tester.pumpWidget(const SizedBox.shrink());
    focus.dispose();
    scroll.dispose();
  });

  test('plain text replaces the selection and paste outside is untouched', () {
    var uploads = 0;
    listen((_, _) async {
      uploads++;
      return _imageId;
    });

    active = false;
    expect(_paste(image: true), isTrue);
    expect(_paste(text: 'мимо'), isTrue);
    expect(editor.document.toPlainText(), 'Исходный текст\n');
    active = true;
    expect(_paste(text: 'Новый'), isFalse);
    expect(editor.document.toPlainText(), 'Новый текст\n');
    expect(uploads, 0);
  });

  test('rejected upload keeps the text and existing attachment', () async {
    editor.document = Document.fromJson([
      {'insert': 'Текст\n'},
      imageEmbedOp(_imageId),
      {'insert': '\n'},
    ]);
    final before = editor.document.toDelta().toJson();
    listen((_, _) async => throw StateError('upload rejected'));

    expect(_paste(image: true), isFalse);
    await expectLater(insertion, throwsStateError);
    expect(editor.document.toDelta().toJson(), before);
  });

  test('switching notes during upload leaves both notes untouched', () async {
    final started = Completer<void>();
    final uploaded = Completer<String>();
    listen((_, _) {
      started.complete();
      return uploaded.future;
    });
    final original = editor.document;
    expect(_paste(image: true), isFalse);
    await started.future;
    session++;
    editor.document = Document.fromJson([
      {'insert': 'Другая заметка\n'},
    ]);
    uploaded.complete(_imageId);
    await insertion;
    expect(original.toPlainText(), 'Исходный текст\n');
    expect(editor.document.toPlainText(), 'Другая заметка\n');
    original.close();
  });
}
