import 'dart:convert';
import 'dart:js_interop';

import 'package:calendar_notes/firebase_options.dart';
import 'package:calendar_notes/main.dart' show CalendarPage;
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:table_calendar/table_calendar.dart';

@JS('selectDestination')
external set _selectDestination(JSFunction callback);

// Expose layout coordinates only. The runner opens the real menu with Win32 input.
@JS('linkHitPoints')
external set _hitPoints(JSFunction callback);

@JS('hitLinkText')
external set _hitLinkText(JSFunction callback);

@JS('noteCaret')
external set _noteCaret(int offset);

@JS('linkDocument')
external set _document(JSFunction callback);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  _hitLinkText = ((double x, double y) {
    final result = HitTestResult();
    final binding = WidgetsBinding.instance;
    binding.hitTestInView(result, Offset(x, y),
        binding.platformDispatcher.views.first.viewId);
    for (final entry in result.path) {
      final target = entry.target;
      if (target is TextSpan && target.recognizer != null) return target.text;
    }
    return null;
  }).toJS;
  _document = (() {
    String? delta;
    void visit(Element element) {
      final widget = element.widget;
      if (widget is QuillEditor) {
        _noteCaret = widget.controller.selection.extentOffset;
        delta = jsonEncode(widget.controller.document.toDelta().toJson());
        return;
      }
      element.visitChildren(visit);
    }
    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    return delta;
  }).toJS;
  _hitPoints = (() {
    final points = <String, List<double>>{};
    void visit(RenderObject render) {
      if (render is RenderParagraph && render.hasSize) {
        final label = render.text.toPlainText();
        if (label.contains('артинк')) points[label] = [0, 0];
        if (label.startsWith('Open the ') || label == 'Открыть' ||
            label.startsWith('Root') || label.startsWith('Target') ||
            label.startsWith('Draft') || label.startsWith('http://127.0.0.1:') ||
            label == 'Изменить' || label == 'Убрать ссылку') {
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
  final body = List.filled(8, 'A long note line under the hyperlink popup.').join('\n');
  final list = jsonEncode([
    {'insert': 'Root'},
    {'insert': '\n', 'attributes': {'list': 'ordered'}},
    {'insert': 'Open the first destination', 'attributes': {
      'bold': true, 'link': Uri.base.resolve('/first.html').toString(),
    }},
    {'insert': '\n', 'attributes': {'list': 'ordered', 'indent': 1}},
    {'insert': 'Child'},
    {'insert': '\n', 'attributes': {'list': 'ordered', 'indent': 2}},
  ]);
  final doc = jsonEncode([
    for (final name in ['first', 'second']) ...[
      {
        'insert': 'Open the $name destination',
        'attributes': {'link': Uri.base.resolve('/$name.html').toString()},
      },
      {'insert': '\n'},
    ],
    {'insert': 'Draft\n$body\n'},
  ]);
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  await FirebaseAuth.instance.useAuthEmulator('127.0.0.1', 9099);
  FirebaseFirestore.instance.useFirestoreEmulator('127.0.0.1', 8080);
  final user = (await FirebaseAuth.instance.signInAnonymously()).user!;
  final day = DateTime.now().toIso8601String().split('T').first;
  await FirebaseFirestore.instance.collection('users').doc(user.uid)
      .collection('notes').doc(day).set({
    'delta': doc,
    'text': 'Open the first destination\nOpen the second destination\nDraft\n$body\n',
    'accent': '#FFD54A',
    'updatedAt': FieldValue.serverTimestamp(),
  });
  final today = DateTime.now();
  final source = DateTime(today.year, today.month, today.day == 13 ? 12 : 13);
  final other = DateTime(today.year, today.month, today.day == 14 ? 15 : 14);
  final notes = FirebaseFirestore.instance.collection('users').doc(user.uid)
      .collection('notes');
  Future<void> seed(DateTime date, String delta, String text) =>
      notes.doc(date.toIso8601String().split('T').first).set({
        'delta': delta,
        'text': text,
        'accent': '#FFD54A',
        'updatedAt': FieldValue.serverTimestamp(),
      });
  await seed(source, list, 'Root\nOpen the first destination\nChild\n');
  await seed(other, jsonEncode([{'insert': 'Target\n'}]), 'Target\n');
  var offline = true;
  _selectDestination = ((bool destination) {
    final date = destination ? other : source;
    void visit(Element element) {
      final widget = element.widget;
      if (widget is TableCalendar) {
        widget.onDaySelected!(date, date);
        return;
      }
      element.visitChildren(visit);
    }
    WidgetsBinding.instance.rootElement?.visitChildren(visit);
    if (offline) {
      offline = false;
      FirebaseFirestore.instance.enableNetwork();
    }
  }).toJS;
  // Keep edits pending during the original tab-switching checks.
  await FirebaseFirestore.instance.disableNetwork();
  runApp(MaterialApp(
    title: 'Calendar link menu fixture',
    localizationsDelegates: const [FlutterQuillLocalizations.delegate],
    home: CalendarPage(uid: user.uid),
  ));
}
