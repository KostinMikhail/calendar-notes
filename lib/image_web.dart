// Браузер: картинки для заметок — сжатие (canvas), чтение из буфера обмена
// (Ctrl+V) и перетаскивание файлов. Только dart:js_interop (из SDK), без
// новых пакетов. Для тестов и других платформ — image_web_stub.dart.
import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:math';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'images.dart'
    show EncodedImage, kImageMaxSide, kMaxImageDataLength, encodedImageProblem;

// ---------- типы браузера ----------

extension type _Blob(JSObject _) implements JSObject {
  external String get type;
  external int get size;
  external JSPromise<JSArrayBuffer> arrayBuffer();
}

@JS('Blob')
extension type _NewBlob._(JSObject _) implements _Blob {
  external factory _NewBlob(JSArray<JSAny> parts, JSObject options);
}

@JS('createImageBitmap')
external JSPromise<_ImageBitmap> _createImageBitmap(JSObject source);

extension type _ImageBitmap(JSObject _) implements JSObject {
  external int get width;
  external int get height;
  external void close();
}

@JS('document')
external _Document get _document;

extension type _Document(JSObject _) implements JSObject {
  external JSObject createElement(String tag);
  external void addEventListener(String type, JSFunction listener,
      [bool? useCapture]);
  external void removeEventListener(
      String type, JSFunction listener, bool useCapture);
}

extension type _Canvas(JSObject _) implements JSObject {
  external set width(int v);
  external set height(int v);
  external _Context2D? getContext(String id);
  external void toBlob(JSFunction callback, String type, num quality);
}

extension type _Context2D(JSObject _) implements JSObject {
  external set fillStyle(String v);
  external set imageSmoothingQuality(String v);
  external void fillRect(num x, num y, num w, num h);
  external void drawImage(JSObject image, num x, num y, num w, num h);
}

extension type _PasteEvent(JSObject _) implements JSObject {
  external _DataTransfer? get clipboardData;
  external void preventDefault();
  external void stopImmediatePropagation();
}

extension type _DragEvent(JSObject _) implements JSObject {
  external void preventDefault();
  external _DataTransfer? get dataTransfer;
}

extension type _DataTransfer(JSObject _) implements JSObject {
  external JSObject get types;
  external _FileList get files;
  external _ClipboardItems get items;
  external String getData(String type);
  external void setData(String type, String value);
  external set dropEffect(String v);
}

extension type _FileList(JSObject _) implements JSObject {
  external int get length;
  external _Blob? item(int i);
}

extension type _ClipboardItems(JSObject _) implements JSObject {
  external int get length;
  _ClipboardItem? item(int index) {
    final item = getProperty<JSObject?>(index.toJS);
    return item == null ? null : _ClipboardItem(item);
  }
}

extension type _ClipboardItem(JSObject _) implements JSObject {
  external String get kind;
  external String get type;
  external _Blob? getAsFile();
}

Future<Uint8List> _bytesOf(_Blob b) async =>
    (await b.arrayBuffer().toDart).toDart.asUint8List();

// ---------- сжатие ----------

Future<_Blob?> _toBlob(_Canvas c, String type, double quality) {
  final done = Completer<_Blob?>();
  c.toBlob(
      ((JSObject? b) {
        if (!done.isCompleted) done.complete(b == null ? null : _Blob(b));
      }).toJS,
      type,
      quality);
  return done.future.timeout(const Duration(seconds: 20), onTimeout: () => null);
}

_Canvas _canvas(int w, int h) {
  final c = _Canvas(_document.createElement('canvas'));
  c.width = w;
  c.height = h;
  return c;
}

/// Картинка (любой формат, который умеет браузер) → WebP (или JPEG, где
/// WebP не кодируется) не больше [kImageMaxSide] по длинной стороне и не
/// длиннее [kMaxImageDataLength] в base64. null — открыть не удалось или
/// не помещается даже после сжатия.
Future<EncodedImage?> compressImage(Uint8List bytes, String mime) async {
  _ImageBitmap bmp;
  try {
    final blob = _NewBlob([bytes.toJS].toJS, {'type': mime}.jsify() as JSObject);
    bmp = await _createImageBitmap(blob).toDart;
  } catch (_) {
    return null;
  }
  try {
    final sw = bmp.width, sh = bmp.height;
    if (sw <= 0 || sh <= 0) return null;
    for (final side in [kImageMaxSide, 1280, 1024, 800, 640]) {
      final scale = min(1.0, side / max(sw, sh));
      final w = max(1, (sw * scale).round());
      final h = max(1, (sh * scale).round());
      for (final q in [0.85, 0.72, 0.6]) {
        // WebP сохраняет прозрачность
        final c = _canvas(w, h);
        final ctx = c.getContext('2d');
        if (ctx == null) return null;
        ctx.imageSmoothingQuality = 'high';
        ctx.drawImage(bmp, 0, 0, w, h);
        var out = await _toBlob(c, 'image/webp', q);
        var outMime = 'image/webp';
        if (out == null || out.type != 'image/webp') {
          // браузер не кодирует WebP (Safari) — JPEG на белом фоне
          final j = _canvas(w, h);
          final jctx = j.getContext('2d');
          if (jctx == null) return null;
          jctx.fillStyle = '#ffffff';
          jctx.fillRect(0, 0, w, h);
          jctx.imageSmoothingQuality = 'high';
          jctx.drawImage(bmp, 0, 0, w, h);
          out = await _toBlob(j, 'image/jpeg', q);
          outMime = 'image/jpeg';
        }
        if (out == null) return null;
        final data = await _bytesOf(out);
        final img =
            EncodedImage(bytes: data, mime: outMime, width: w, height: h);
        if (img.dataLength <= kMaxImageDataLength &&
            encodedImageProblem(img) == null) {
          return img;
        }
      }
    }
    return null;
  } catch (_) {
    return null;
  } finally {
    try {
      bmp.close();
    } catch (_) {}
  }
}

// ---------- буфер обмена ----------

/// Читаем данные самого события paste, без разрешения navigator.clipboard.
void listenNotePaste(bool Function()? isActive,
    void Function(Future<(Uint8List, String)> reader)? onImage,
    void Function(String text, bool hasHtml)? onText, {
    (String, String)? Function()? copySelection,
    bool Function(String plain, String encoded)? pasteSelection,
  }) {
  const format = 'application/x-calendar-notes-delta';
  final oldCopy = _copyListener;
  if (oldCopy != null) {
    web.window.removeEventListener('copy', oldCopy, true.toJS);
    web.window.removeEventListener('keydown', _copyKey!, true.toJS);
    _copyKey = null;
    _copyListener = null;
  }
  final previous = _pasteListener;
  if (previous != null) {
    _document.removeEventListener('paste', previous, true);
    _pasteListener = null;
  }
  if (isActive == null || onImage == null || onText == null) return;

  if (copySelection != null) {
    // Quill's shortcut writes plain text asynchronously, overwriting the
    // browser's copy event. Let Chrome handle Ctrl+C before Flutter sees it.
    final key = ((web.KeyboardEvent event) {
      if (event.code == 'KeyC' && (event.ctrlKey || event.metaKey) &&
          !event.shiftKey && !event.altKey && isActive() &&
          copySelection() != null) {
        event.stopImmediatePropagation();
      }
    }).toJS;
    _copyKey = key;
    web.window.addEventListener('keydown', key, true.toJS);
    final copy = ((JSObject e) {
      if (!isActive()) return;
      final event = _PasteEvent(e);
      final data = event.clipboardData;
      final fragment = copySelection();
      if (data == null || fragment == null) return;
      data.setData('text/plain', fragment.$1);
      data.setData(format, fragment.$2);
      event.preventDefault();
      event.stopImmediatePropagation();
    }).toJS;
    _copyListener = copy;
    web.window.addEventListener('copy', copy, true.toJS);
  }
  final listener = ((JSObject e) {
    if (!isActive()) return;
    final event = _PasteEvent(e);
    final data = event.clipboardData;
    if (data == null) return;
    final image = _firstImage(data);
    final text = image == null ? data.getData('text/plain') : '';
    final hasHtml = image == null && data.getData('text/html').isNotEmpty;
    if (image == null && text.isEmpty && !hasHtml) return;
    event.preventDefault();
    event.stopImmediatePropagation();
    if (image != null) {
      onImage(_readPastedImage(image));
    } else {
      final rich = data.getData(format);
      if (rich.isNotEmpty && pasteSelection?.call(text, rich) == true) return;
      onText(text, hasHtml);
    }
  }).toJS;
  _pasteListener = listener;
  _document.addEventListener('paste', listener, true);
}

JSFunction? _copyKey;
JSFunction? _copyListener;
JSFunction? _pasteListener;

_Blob? _firstImage(_DataTransfer data) {
  final files = data.files;
  for (var i = 0; i < files.length; i++) {
    final file = files.item(i);
    if (file != null && file.type.startsWith('image/')) return file;
  }
  final items = data.items;
  for (var i = 0; i < items.length; i++) {
    final item = items.item(i);
    if (item == null || item.kind != 'file' || !item.type.startsWith('image/')) {
      continue;
    }
    final file = item.getAsFile();
    if (file != null) return file;
  }
  return null;
}

Future<(Uint8List, String)> _readPastedImage(_Blob image) async =>
    (await _bytesOf(image), image.type);

// ---------- перетаскивание ----------

void Function(List<(Uint8List, String)> images, int otherFiles)? _onDrop;
bool _dropListening = false;

bool _hasFiles(_DataTransfer? dt) {
  if (dt == null) return false;
  try {
    final r = dt.types.callMethod<JSAny?>('includes'.toJS, 'Files'.toJS);
    return r.isA<JSBoolean>() && (r as JSBoolean).toDart;
  } catch (_) {
    return false;
  }
}

/// Файлы, брошенные на страницу. Брошенный файл браузер больше не
/// открывает вместо приложения (это потеряло бы несохранённый текст).
/// [onDrop] получает картинки и число остальных (не картинок) файлов;
/// null — снять получателя.
void listenImageDrops(
    void Function(List<(Uint8List, String)> images, int otherFiles)? onDrop) {
  _onDrop = onDrop;
  if (_dropListening) return;
  _dropListening = true;
  try {
    _document.addEventListener(
        'dragover',
        ((JSObject e) {
          final ev = _DragEvent(e);
          final dt = ev.dataTransfer;
          if (!_hasFiles(dt)) return;
          ev.preventDefault();
          try {
            dt!.dropEffect = _onDrop == null ? 'none' : 'copy';
          } catch (_) {}
        }).toJS);
    _document.addEventListener(
        'drop',
        ((JSObject e) {
          final ev = _DragEvent(e);
          final dt = ev.dataTransfer;
          if (!_hasFiles(dt)) return;
          ev.preventDefault();
          final cb = _onDrop;
          if (cb == null) return;
          final files = dt!.files;
          final blobs = <_Blob>[];
          var others = 0;
          for (var i = 0; i < files.length; i++) {
            final f = files.item(i);
            if (f == null) continue;
            if (f.type.startsWith('image/')) {
              blobs.add(f);
            } else {
              others++;
            }
          }
          unawaited(() async {
            final out = <(Uint8List, String)>[];
            for (final b in blobs) {
              try {
                out.add((await _bytesOf(b), b.type));
              } catch (_) {
                others++;
              }
            }
            _onDrop?.call(out, others);
          }());
        }).toJS);
  } catch (_) {
    _dropListening = false;
  }
}
