// Native builds use Quill's standard paragraph painter.
import 'package:flutter/widgets.dart';

Widget browserNoteText(
  Widget editor,
  Listenable changes,
  ScrollController scroll,
  bool visible,
) => editor;
TextSpan browserNoteSpan(BuildContext context, TextSpan span) => span;
