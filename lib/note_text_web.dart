// Keep Quill's layout, hit testing, selection, IME and document model. Paint
// the glyphs of note paragraphs as visible SVG text in one browser surface.
// Chrome can highlight that text directly, including across adjacent styles.
import 'dart:js_interop';
import 'dart:math' as math;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

const _svgNS = 'http://www.w3.org/2000/svg';
web.Element _svg(String name) => web.document.createElementNS(_svgNS, name);

Widget browserNoteText(
  Widget editor,
  Listenable changes,
  ScrollController scroll,
  bool visible,
) => _NoteText(
  changes: changes,
  scroll: scroll,
  visible: visible,
  child: editor,
);

TextSpan browserNoteSpan(BuildContext context, TextSpan span) {
  final scope = context.dependOnInheritedWidgetOfExactType<_InkScope>();
  if (scope == null || !scope.ready) return span;
  scope.schedule();
  return _BrowserSpan(span);
}

class _BrowserSpan extends TextSpan {
  _BrowserSpan(this.original)
    : super(
        text: original.text,
        recognizer: original.recognizer,
        mouseCursor: original.mouseCursor,
        // Only glyph ink moves to SVG. Quill still paints backgrounds,
        // selection, decorations, the caret, and inline widgets.
        style: (original.style ?? const TextStyle()).copyWith(
          foreground: Paint()..color = const Color(0x00000000),
          decorationColor:
              original.style?.decorationColor ?? original.style?.color,
        ),
      );
  final TextSpan original;
}

class _InkScope extends InheritedWidget {
  const _InkScope({
    required this.ready,
    required this.schedule,
    required super.child,
  });
  final bool ready;
  final VoidCallback schedule;
  @override
  bool updateShouldNotify(_InkScope old) => ready != old.ready;
}

class _NoteText extends StatefulWidget {
  const _NoteText({
    required this.child,
    required this.changes,
    required this.scroll,
    required this.visible,
  });
  final Widget child;
  final Listenable changes;
  final ScrollController scroll;
  final bool visible;

  @override
  State<_NoteText> createState() => _NoteTextState();
}

class _NoteTextState extends State<_NoteText> {
  final _editor = GlobalKey();
  final _lines = <RenderParagraph, _LineInk>{};
  web.Element? _svgRoot;
  web.HTMLElement? _host;
  late final JSFunction _onBrowserScroll = ((web.Event _) {
    final scroll = widget.scroll;
    if (!mounted || !widget.visible || !scroll.hasClients) return;
    final target = _host!.scrollTop.clamp(0.0, scroll.position.maxScrollExtent);
    if ((scroll.offset - target).abs() > 1) scroll.jumpTo(target);
  }).toJS;
  bool _pending = false;

  @override
  void initState() {
    super.initState();
    widget.changes.addListener(_schedule);
    widget.scroll.addListener(_schedule);
  }

  @override
  void didUpdateWidget(_NoteText old) {
    super.didUpdateWidget(old);
    if (old.changes != widget.changes) {
      old.changes.removeListener(_schedule);
      widget.changes.addListener(_schedule);
    }
    if (old.scroll != widget.scroll) {
      old.scroll.removeListener(_schedule);
      widget.scroll.addListener(_schedule);
    }
    _schedule();
  }

  @override
  void dispose() {
    widget.changes.removeListener(_schedule);
    widget.scroll.removeListener(_schedule);
    _host?.removeEventListener('scroll', _onBrowserScroll);
    super.dispose();
  }

  void _schedule() {
    if (_pending) return;
    _pending = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pending = false;
      if (mounted) _sync();
    });
  }

  void _created(Object element) {
    if (!mounted) return;
    final host = element as web.HTMLElement;
    host.style.cssText =
        'width:100%;height:100%;pointer-events:none;overflow-x:clip;overflow-y:auto;scrollbar-width:none';
    _host = host;
    host.addEventListener('scroll', _onBrowserScroll);
    final svg = _svg('svg')
      ..setAttribute('width', '100%')
      ..setAttribute('height', '100%')
      ..setAttribute('aria-hidden', 'true')
      ..setAttribute('style', 'display:block;white-space:pre;overflow:clip');
    host.appendChild(svg);
    setState(() => _svgRoot = svg);
    _schedule();
  }

  void _sync() {
    final root = _svgRoot;
    final editor = _editor.currentContext?.findRenderObject();
    if (root == null || editor is! RenderBox || !editor.hasSize) return;
    final scroll = widget.scroll;
    final offset = scroll.hasClients ? scroll.offset : 0.0;
    final extent = scroll.hasClients ? scroll.position.maxScrollExtent : 0.0;
    root.setAttribute('height', (editor.size.height + extent).toString());
    final host = _host!;
    if ((host.scrollTop - offset).abs() > 0.5) host.scrollTop = offset;
    final present = <RenderParagraph>{};
    void visit(RenderObject node) {
      if (node is RenderParagraph && node.hasSize) {
        final at = node.localToGlobal(Offset.zero, ancestor: editor);
        {
          final line = _lines[node] ?? _LineInk();
          line.update(node, at.translate(0, offset));
          if (line.hasInk) {
            present.add(node);
            if (!_lines.containsKey(node)) {
              _lines[node] = line;
              root.appendChild(line.element);
            }
          }
        }
      }
      node.visitChildren(visit);
    }

    if (widget.visible) editor.visitChildren(visit);
    _lines.removeWhere((paragraph, line) {
      if (present.contains(paragraph)) return false;
      line.element.remove();
      return true;
    });
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, constraints) {
      _schedule();
      return Stack(
        fit: StackFit.expand,
        children: [
          _InkScope(
            ready: _svgRoot != null,
            schedule: _schedule,
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _schedule();
                WidgetsBinding.instance.ensureVisualUpdate();
                return false;
              },
              child: KeyedSubtree(key: _editor, child: widget.child),
            ),
          ),
          IgnorePointer(
            child: HtmlElementView.fromTagName(
              tagName: 'div',
              onElementCreated: _created,
              hitTestBehavior: PlatformViewHitTestBehavior.transparent,
            ),
          ),
        ],
      );
    },
  );
}

// Preserve browser text nodes while the caret blinks or the viewport scrolls,
// so the browser's current Find result stays selected.
class _LineInk {
  static final _spaceRuns = RegExp(r'\s{2,}|\s+$');
  late final element = _svg('text');
  InlineSpan? _text;
  Size? _size;
  TextScaler? _scale;
  TextAlign? _align;
  TextDirection? _direction;
  Offset? _position;
  bool hasInk = false;

  void update(RenderParagraph paragraph, Offset origin) {
    if (_position != origin) {
      _position = origin;
      element.setAttribute('transform', 'translate(${origin.dx} ${origin.dy})');
    }
    if (identical(_text, paragraph.text) &&
        _size == paragraph.size &&
        _scale == paragraph.textScaler &&
        _align == paragraph.textAlign &&
        _direction == paragraph.textDirection) {
      return;
    }
    _text = paragraph.text;
    _size = paragraph.size;
    _scale = paragraph.textScaler;
    _align = paragraph.textAlign;
    _direction = paragraph.textDirection;
    element.textContent = '';
    hasInk = false;
    var offset = 0;
    void spans(InlineSpan span, TextStyle parent) {
      if (span is! TextSpan) {
        offset += span.toPlainText(includeSemanticsLabels: false).length;
        return;
      }
      final source = span is _BrowserSpan ? span.original : span;
      final style = parent.merge(source.style);
      final text = source.text ?? '';
      if (span is _BrowserSpan && text.isNotEmpty) {
        // SVG may collapse repeated or trailing whitespace when fitting
        // textLength. Keep its advance separate from the painted glyphs.
        var from = 0;
        for (final gap in _spaceRuns.allMatches(text)) {
          if (from < gap.start) {
            _paintRun(paragraph, offset + from, text.substring(from, gap.start), style);
          }
          _paintRun(paragraph, offset + gap.start, gap.group(0)!, style, fitGlyphs: false);
          from = gap.end;
        }
        if (from < text.length) {
          _paintRun(paragraph, offset + from, text.substring(from), style);
        }
      }
      offset += text.length;
      for (final child in source.children ?? const <InlineSpan>[]) {
        spans(child, style);
      }
    }

    spans(paragraph.text, const TextStyle());
  }

  void _paintRun(
    RenderParagraph paragraph,
    int start,
    String text,
    TextStyle style, {
    bool fitGlyphs = true,
  }) {
    // A wrapped or bidirectional run has multiple boxes. Find the logical
    // range for each box without splitting surrogate pairs or graphemes.
    final boxes = paragraph.getBoxesForSelection(
      TextSelection(baseOffset: start, extentOffset: start + text.length),
    );
    var index = 0;
    for (final box in boxes) {
      final rtl = box.direction == TextDirection.rtl;
      final trailing = rtl ? box.left : box.right;
      final hit =
          paragraph
              .getPositionForOffset(
                Offset(trailing, (box.top + box.bottom) / 2),
              )
              .offset -
          start;
      final end = identical(box, boxes.last)
          ? text.length
          : hit.clamp(index, text.length);
      if (end <= index) continue;
      final part = _svg('tspan')
        ..setAttribute('x', (rtl ? box.right : box.left).toString())
        ..setAttribute('y', ((box.top + box.bottom) / 2).toString())
        ..setAttribute('dominant-baseline', 'central')
        ..setAttribute('direction', rtl ? 'rtl' : 'ltr')
        ..setAttribute('unicode-bidi', 'isolate')
        ..setAttribute(
          'font-family',
          '${style.fontFamily ?? 'Roboto'}, sans-serif',
        )
        ..setAttribute(
          'font-size',
          paragraph.textScaler.scale(style.fontSize ?? 14).toString(),
        )
        ..setAttribute(
          'font-weight',
          (style.fontWeight?.value ?? 400).toString(),
        )
        ..setAttribute(
          'font-style',
          style.fontStyle == FontStyle.italic ? 'italic' : 'normal',
        )
        ..setAttribute(
          'fill',
          _cssColor(style.color ?? const Color(0xff000000)),
        )
        ..textContent = text.substring(index, end);
      final width = math.max(0.0, box.right - box.left);
      if (fitGlyphs && width > 0) {
        part.setAttribute('textLength', width.toString());
        part.setAttribute('lengthAdjust', 'spacingAndGlyphs');
      }
      element.appendChild(part);
      hasInk = true;
      index = end;
    }
  }

  String _cssColor(Color color) {
    final argb = color.toARGB32();
    return 'rgba(${(argb >> 16) & 255},${(argb >> 8) & 255},${argb & 255},${color.a})';
  }
}
