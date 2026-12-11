import 'dart:js_interop';

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

// The popup row keeps its Flutter label, keyboard activation and focus order.
// Only pointer activation goes through the anchor and Chrome's default action.
Widget browserOpenLink(Uri uri, VoidCallback dismiss) =>
    HtmlElementView.fromTagName(
      tagName: 'a',
      onElementCreated: (element) {
        final link = element as web.HTMLAnchorElement;
        link
          ..href = uri.toString()
          ..target = '_blank'
          ..rel = 'noopener noreferrer'
          ..tabIndex = -1
          ..draggable = false
          ..classList.add('calendar-menu-open-link')
          ..setAttribute('aria-label', 'Открыть')
          ..style.cssText = 'display:block;width:100%;height:100%;pointer-events:auto;cursor:pointer';
        final stop = ((web.Event event) => event.stopPropagation()).toJS;
        for (final type in ['pointerdown', 'pointerup', 'mouseup']) {
          link.addEventListener(type, stop);
        }
        // A menu press must not focus the platform view or start autoscroll
        // between down and up. Leave navigation to click / auxclick.
        link.addEventListener('mousedown', ((web.MouseEvent event) {
          event.stopPropagation();
          if (event.button == 0 || event.button == 1) event.preventDefault();
        }).toJS);
        final activate = ((web.MouseEvent event) {
          event.stopPropagation();
          if (event.button == 0 || event.button == 1) {
            // Start closing the Flutter route before Chrome backgrounds the tab.
            // Flutter updates the view on the next frame. Neither click event
            // is canceled, so the browser still follows the original anchor.
            dismiss();
          }
        }).toJS;
        link.addEventListener('click', activate);
        link.addEventListener('auxclick', activate);
      },
    );
