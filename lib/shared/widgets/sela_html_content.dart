import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_widget_from_html_core/flutter_widget_from_html_core.dart';

/// Sub-widget aislado para renderizar HTML (`HtmlWidget`), de modo que el
/// árbol HTML solo se reconstruya cuando cambian sus propios parámetros.
class SelaHtmlContent extends StatelessWidget {
  const SelaHtmlContent({
    super.key,
    required this.html,
    required this.textStyle,
    this.factoryBuilder,
    this.customStylesBuilder,
    this.onTapUrl,
  });

  final String html;
  final TextStyle textStyle;
  final WidgetFactory Function()? factoryBuilder;
  final Map<String, String>? Function(dynamic element)? customStylesBuilder;
  final FutureOr<bool> Function(String url)? onTapUrl;

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: HtmlWidget(
        html,
        factoryBuilder: factoryBuilder,
        textStyle: textStyle,
        customStylesBuilder: customStylesBuilder,
        onTapUrl: onTapUrl,
      ),
    );
  }
}
