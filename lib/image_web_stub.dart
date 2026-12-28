// Не браузер (тесты, Android/iOS): сжатия, чтения картинки из буфера и
// перетаскивания файлов нет.
import 'dart:typed_data';

import 'images.dart' show EncodedImage;

Future<EncodedImage?> compressImage(Uint8List bytes, String mime) async => null;

void listenNotePaste(bool Function()? isActive,
    void Function(Future<(Uint8List, String)> reader)? onImage,
    void Function(String text, bool hasHtml)? onText, {
    (String, String)? Function()? copySelection,
    bool Function(String plain, String encoded)? pasteSelection,
  }) {}

void listenImageDrops(
    void Function(List<(Uint8List, String)> images, int otherFiles)? onDrop) {}
