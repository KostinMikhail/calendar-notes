import 'dart:convert';
import 'dart:js_interop';

import 'package:calendar_notes/main.dart' show debugTemplatesEditor;
import 'package:calendar_notes/templates.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart';

// Expose layout coordinates only. The runner opens the real menu with Win32 input.
@JS('linkHitPoints')
external set _hitPoints(JSFunction callback);

void main() {
  _hitPoints = (() {
    final points = <String, List<double>>{};
    void visit(RenderObject render) {
      if (render is RenderParagraph && render.hasSize) {
        final label = render.text.toPlainText();
        if (label.startsWith('Open the ')) {
          final boxes = render.getBoxesForSelection(
            const TextSelection(baseOffset: 1, extentOffset: 2),
          );
          if (boxes.isNotEmpty) {
            final p = render.localToGlobal(boxes.first.toRect().center);
            points[label.trim()] = [p.dx, p.dy];
          }
        }
      }
      render.visitChildren(visit);
    }
    WidgetsBinding.instance.rootElement?.findRenderObject()?.visitChildren(visit);
    return points.jsify();
  }).toJS;
  final doc = jsonEncode([
    for (final name in ['first', 'second']) ...[
      {
        'insert': 'Open the $name destination',
        'attributes': {'link': Uri.base.resolve('/$name.html').toString()},
      },
      {'insert': '\n'},
    ],
  ]);
  runApp(MaterialApp(
    title: "Calendar link menu fixture",
    localizationsDelegates: const [FlutterQuillLocalizations.delegate],
    home: Scaffold(body: debugTemplatesEditor(
      TemplateSettings(weekdays: {for (var day = 1; day <= 7; day++) day: doc}),
      FirestoreTemplateStore(() => null),
    )),
  ));
}
