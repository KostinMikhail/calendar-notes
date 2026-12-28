import 'dart:convert';

import 'package:flutter/services.dart' show TextSelection;
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_quill/quill_delta.dart';

import 'dividers.dart';
import 'editor_utils.dart';
import 'limits.dart';

/// Quill stores list type and depth on the newline, which Ctrl+A excludes
/// for the last paragraph. Carry that newline only in the rich fragment.
(String, String)? copyNoteSelection(QuillController editor) {
  final selection = editor.selection;
  if (!selection.isValid || selection.isCollapsed) return null;
  final text = editor.document.toPlainText();
  final start = selection.start;
  final end = selection.end.clamp(0, text.length - 1);
  if (end <= start) return null;
  final plain = text.substring(start, end);
  if (plain.contains('\uFFFC')) return null;
  final atLineStart = start == 0 || text[start - 1] == '\n';
  final fragment = Delta();
  var offset = 0;
  for (final op in editor.document.toDelta().toList()) {
    final value = op.data;
    final next = offset + (op.length ?? 0);
    if (value is String && next > start && offset < end) {
      fragment.insert(value.substring(
          (start - offset).clamp(0, value.length),
          (end - offset).clamp(0, value.length)), op.attributes);
    }
    if (next > end) {
      if ((atLineStart || plain.contains('\n')) &&
          !plain.endsWith('\n') && text[end] == '\n' &&
          op.attributes?['list'] != null) {
        fragment.insert('\n', op.attributes);
      }
      break;
    }
    offset = next;
  }
  if (fragment.toList().every((op) => op.attributes?.isEmpty ?? true)) {
    return null; // Keep Quill's existing plain-text and URL shortcuts.
  }
  return (plain, jsonEncode(fragment.toJson()));
}

/// Clipboard bytes can come from another application. Accept only styled
/// text inserts, never retains, deletes, embedded objects or untrusted URLs.
bool pasteNoteSelection(QuillController editor, String plain, String encoded) {
  final sel = editor.selection;
  if (editor.readOnly || !sel.isValid || encoded.length > kMaxNoteDeltaLength) {
    return false;
  }
  final Object? decoded;
  try {
    decoded = jsonDecode(encoded);
  } on FormatException {
    return false;
  }
  if (decoded is! List || decoded.isEmpty) return false;
  final buffer = StringBuffer();
  final parts = <(String, Map<String, dynamic>?)>[];
  for (final op in decoded) {
    if (op is! Map || op['insert'] is! String) return false;
    final value = op['insert'] as String;
    if (value.isEmpty) return false;
    final attrs = op['attributes'];
    if (attrs != null && attrs is! Map<String, dynamic>) return false;
    final styles = <String, dynamic>{};
    if (attrs is Map<String, dynamic>) {
      final link = attrs['link'];
      if (link is String && safeLinkUri(link) != null) styles['link'] = link;
      for (final key in ['bold', 'italic', 'underline', 'strike', 'code']) {
        if (attrs[key] == true) styles[key] = true;
      }
      final color = attrs['color'];
      if (color is String && RegExp(r'^#[\da-fA-F]{6}([\da-fA-F]{2})?$').hasMatch(color)) {
        styles['color'] = color;
      }
      if (value.replaceAll('\n', '').isEmpty) {
        final list = attrs['list'];
        if (const ['ordered', 'bullet', 'checked', 'unchecked'].contains(list)) {
          styles['list'] = list;
        }
        final indent = attrs['indent'];
        if (indent is int && indent > 0 && indent <= 8) styles['indent'] = indent;
      }
    }
    buffer.write(value);
    parts.add((value, styles.isEmpty ? null : styles));
  }
  final rich = buffer.toString();
  final text = cleanPlainText(plain);
  if (text.isEmpty || (rich != text && rich != '$text\n')) return false;

  final doc = editor.document.toPlainText();
  final change = Delta()..retain(sel.start);
  var caret = sel.start;
  // Isolate a list from adjacent text so its markers cannot format that text.
  final firstLine = parts.firstWhere((p) => p.$1.contains('\n'), orElse: () => ('', null));
  if (firstLine.$2?['list'] != null && sel.start > 0 && doc[sel.start - 1] != '\n') {
    final current = editor.document.collectStyle(sel.start, 0).attributes;
    change.insert('\n', {
      for (final key in ['list', 'indent'])
        if (current.containsKey(key)) key: current[key]!.value,
    });
    caret++;
  }
  for (final (value, attrs) in parts) {
    change.insert(value, attrs);
    caret += value.length;
  }
  var end = sel.end;
  if (rich != text && end < doc.length && doc[end] == '\n') {
    // Replace the destination terminator instead of creating an empty item.
    end++;
    caret--;
  }
  if (end > sel.start) change.delete(end - sel.start);
  editor.compose(change, sel, ChangeSource.local);
  editor.updateSelection(TextSelection.collapsed(offset: caret), ChangeSource.local);
  return true;
}
