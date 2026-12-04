import 'dart:convert';

import 'package:calendar_notes/main.dart' show debugTemplatesEditor;
import 'package:calendar_notes/templates.dart';
import 'package:flutter/material.dart';
import 'package:flutter_quill/flutter_quill.dart';

void main() {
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
    localizationsDelegates: const [FlutterQuillLocalizations.delegate],
    home: Scaffold(body: debugTemplatesEditor(
      TemplateSettings(weekdays: {for (var day = 1; day <= 7; day++) day: doc}),
      FirestoreTemplateStore(() => null),
    )),
  ));
}
