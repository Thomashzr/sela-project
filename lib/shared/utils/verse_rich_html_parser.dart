import '../../features/commentary/providers/commentary_providers.dart'
    show parseBibleRefUriRange;
import 'bible_reference_detector.dart';

/// Tipo de segmento inline al renderizar `VerseDto.richHtml`.
enum VerseSegmentKind { text, strongLink, bibleLink, footnote }

/// Segmento tipado con rango exacto dentro de [ParsedVerseRichHtml.renderedText].
class VerseRichSegment {
  final int start;
  final int end;
  final String text;
  final VerseSegmentKind kind;
  final String? strongCode;
  final String? bibleUri;
  final bool isJesusWords;
  final bool isItalic;
  final bool isBold;
  final bool isHeading;

  const VerseRichSegment({
    required this.start,
    required this.end,
    required this.text,
    required this.kind,
    this.strongCode,
    this.bibleUri,
    this.isJesusWords = false,
    this.isItalic = false,
    this.isBold = false,
    this.isHeading = false,
  });
}

/// Resultado de parsear `VerseDto.richHtml` para renderizado y detección de palabras/Strong.
class ParsedVerseRichHtml {
  final List<VerseRichSegment> segments;
  final String renderedText;

  const ParsedVerseRichHtml({
    required this.segments,
    required this.renderedText,
  });

  /// Devuelve el segmento interactivo (`strongLink` o `bibleLink`) que contiene [offset], si existe.
  VerseRichSegment? findInteractiveSegmentAtOffset(int offset) {
    for (final segment in segments) {
      if (segment.kind != VerseSegmentKind.strongLink &&
          segment.kind != VerseSegmentKind.bibleLink) {
        continue;
      }
      if (offset >= segment.start && offset < segment.end) {
        return segment;
      }
    }
    return null;
  }
}

final RegExp _htmlEntityRegex = RegExp(
  r'&(amp|lt|gt|quot|nbsp|#39|#x27);',
  caseSensitive: false,
);
final RegExp _attrHrefRegex = RegExp(
  r'''href\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
  caseSensitive: false,
);
final RegExp _attrClassRegex = RegExp(
  r'''class\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+))''',
  caseSensitive: false,
);
final RegExp _alphaNumCharRegex = RegExp(r'[A-Za-zÁÉÍÓÚÜÑáéíóúüñ0-9]');

/// Decodifica entidades HTML básicas en una sola pasada sin doble desescape.
String decodeBasicHtmlEntities(String input) {
  if (!input.contains('&')) {
    return input;
  }
  return input.replaceAllMapped(_htmlEntityRegex, (match) {
    final token = match.group(1)!.toLowerCase();
    return switch (token) {
      'amp' => '&',
      'lt' => '<',
      'gt' => '>',
      'quot' => '"',
      'nbsp' => ' ',
      '#39' || '#x27' => "'",
      _ => match.group(0)!,
    };
  });
}

/// Parsea `VerseDto.richHtml` emitido por `sela_core::clean_mybible_text` en segmentos
/// tipados preservando `<a class="strong">`, `<a href="bible://...">`, `<span class="jesus">`,
/// `<em>`, `<strong>`, `<sup class="footnote">` y `<br/>`.
///
/// Cuando [richHtml] está vacío, utiliza [fallbackPlainText].
ParsedVerseRichHtml parseVerseRichHtml({
  required String richHtml,
  required String fallbackPlainText,
}) {
  final trimmedHtml = richHtml.trim();
  if (trimmedHtml.isEmpty) {
    if (fallbackPlainText.isEmpty) {
      return const ParsedVerseRichHtml(
        segments: <VerseRichSegment>[],
        renderedText: '',
      );
    }
    return ParsedVerseRichHtml(
      segments: <VerseRichSegment>[
        VerseRichSegment(
          start: 0,
          end: fallbackPlainText.length,
          text: fallbackPlainText,
          kind: VerseSegmentKind.text,
        ),
      ],
      renderedText: fallbackPlainText,
    );
  }

  final segments = <VerseRichSegment>[];
  final buffer = StringBuffer();
  final styleStack = <String>[];

  var jesusDepth = 0;
  var headingDepth = 0;
  var italicDepth = 0;
  var boldDepth = 0;
  var footnoteDepth = 0;
  var hiddenDepth = 0;

  String? activeAnchorStrongCode;
  String? activeAnchorBibleUri;
  final anchorBuffer = StringBuffer();
  var justClosedStrong = false;

  void pushSegment({
    required String text,
    required VerseSegmentKind kind,
    String? strongCode,
    String? bibleUri,
  }) {
    if (text.isEmpty) {
      return;
    }
    final start = buffer.length;
    buffer.write(text);
    final end = buffer.length;
    segments.add(
      VerseRichSegment(
        start: start,
        end: end,
        text: text,
        kind: kind,
        strongCode: strongCode,
        bibleUri: bibleUri,
        isJesusWords: jesusDepth > 0,
        isItalic: italicDepth > 0,
        isBold: boldDepth > 0,
        isHeading: headingDepth > 0,
      ),
    );
  }

  void ensureSpaceBeforeStrong() {
    final current = buffer.toString();
    if (current.isEmpty) {
      return;
    }
    final last = current[current.length - 1];
    if (last != ' ' &&
        last != '\n' &&
        last != '\t' &&
        last != '(' &&
        last != '[' &&
        last != '«' &&
        last != '“') {
      pushSegment(text: ' ', kind: VerseSegmentKind.text);
    }
  }

  void flushAnchor() {
    final rawText = anchorBuffer.toString();
    anchorBuffer.clear();

    final strongHref = activeAnchorStrongCode;
    final bibleHref = activeAnchorBibleUri;
    activeAnchorStrongCode = null;
    activeAnchorBibleUri = null;

    if (strongHref != null) {
      final code = normalizeStrongCode(strongHref) ??
          normalizeStrongCode(rawText) ??
          rawText.trim();
      if (code.isNotEmpty) {
        ensureSpaceBeforeStrong();
        pushSegment(
          text: code,
          kind: VerseSegmentKind.strongLink,
          strongCode: code,
        );
        justClosedStrong = true;
      }
      return;
    }

    if (bibleHref != null) {
      final label = rawText.isEmpty ? bibleHref : rawText;
      if (justClosedStrong && _startsWithAlphaNum(label)) {
        pushSegment(text: ' ', kind: VerseSegmentKind.text);
      }
      justClosedStrong = false;
      pushSegment(
        text: label,
        kind: VerseSegmentKind.bibleLink,
        bibleUri: bibleHref,
      );
      return;
    }

    if (rawText.isNotEmpty) {
      if (justClosedStrong && _startsWithAlphaNum(rawText)) {
        pushSegment(text: ' ', kind: VerseSegmentKind.text);
      }
      justClosedStrong = false;
      pushSegment(text: rawText, kind: VerseSegmentKind.text);
    }
  }

  var i = 0;
  final len = trimmedHtml.length;

  while (i < len) {
    if (trimmedHtml[i] == '<') {
      final closeIdx = trimmedHtml.indexOf('>', i + 1);
      if (closeIdx != -1) {
        final rawTag = trimmedHtml.substring(i + 1, closeIdx).trim();
        i = closeIdx + 1;
        if (rawTag.isEmpty) {
          continue;
        }

        final isClosing = rawTag.startsWith('/');
        var body = isClosing ? rawTag.substring(1).trim() : rawTag;
        final isSelfClosing = body.endsWith('/');
        if (isSelfClosing) {
          body = body.substring(0, body.length - 1).trim();
        }
        if (body.isEmpty) {
          continue;
        }

        final wsIdx = body.indexOf(RegExp(r'\s'));
        final tagName = (wsIdx == -1 ? body : body.substring(0, wsIdx))
            .toLowerCase();
        final attrs = wsIdx == -1 ? '' : body.substring(wsIdx + 1);

        if (!isClosing) {
          switch (tagName) {
            case 'br':
              if (hiddenDepth == 0) {
                justClosedStrong = false;
                if (activeAnchorStrongCode != null ||
                    activeAnchorBibleUri != null) {
                  anchorBuffer.write('\n');
                } else {
                  pushSegment(text: '\n', kind: VerseSegmentKind.text);
                }
              }
            case 'span':
              if (!isSelfClosing) {
                final cls = _extractAttr(_attrClassRegex, attrs)?.toLowerCase() ?? '';
                if (cls.contains('jesus')) {
                  jesusDepth += 1;
                  styleStack.add('jesus');
                } else if (cls.contains('heading')) {
                  headingDepth += 1;
                  styleStack.add('heading');
                } else if (cls.contains('morph') || cls.contains('note')) {
                  hiddenDepth += 1;
                  styleStack.add('hidden');
                } else {
                  styleStack.add('noop');
                }
              }
            case 'sup':
              if (!isSelfClosing) {
                footnoteDepth += 1;
                styleStack.add('sup');
              }
            case 'em' || 'i':
              if (!isSelfClosing) {
                italicDepth += 1;
                styleStack.add('em');
              }
            case 'strong' || 'b':
              if (!isSelfClosing) {
                boldDepth += 1;
                styleStack.add('strong');
              }
            case 'a':
              if (!isSelfClosing) {
                final href = _extractAttr(_attrHrefRegex, attrs)?.trim() ?? '';
                final cls = _extractAttr(_attrClassRegex, attrs)?.toLowerCase() ?? '';
                final strongFromHref = normalizeStrongCode(href);
                if (strongFromHref != null || cls.contains('strong')) {
                  activeAnchorStrongCode = strongFromHref ?? href;
                  anchorBuffer.clear();
                  styleStack.add('a');
                } else if (parseBibleRefUriRange(href) != null) {
                  activeAnchorBibleUri = href;
                  anchorBuffer.clear();
                  styleStack.add('a');
                } else {
                  styleStack.add('noop');
                }
              }
            default:
              if (!isSelfClosing) {
                styleStack.add('noop');
              }
          }
        } else {
          switch (tagName) {
            case 'span':
              final kind = _popMatching(
                styleStack,
                const {'jesus', 'heading', 'hidden', 'noop'},
              );
              if (kind == 'jesus' && jesusDepth > 0) {
                jesusDepth -= 1;
              } else if (kind == 'heading' && headingDepth > 0) {
                headingDepth -= 1;
              } else if (kind == 'hidden' && hiddenDepth > 0) {
                hiddenDepth -= 1;
              }
            case 'sup':
              if (_popMatching(styleStack, const {'sup'}) == 'sup' &&
                  footnoteDepth > 0) {
                footnoteDepth -= 1;
              }
            case 'em' || 'i':
              if (_popMatching(styleStack, const {'em'}) == 'em' &&
                  italicDepth > 0) {
                italicDepth -= 1;
              }
            case 'strong' || 'b':
              if (_popMatching(styleStack, const {'strong'}) == 'strong' &&
                  boldDepth > 0) {
                boldDepth -= 1;
              }
            case 'a':
              final kind = _popMatching(styleStack, const {'a', 'noop'});
              if (kind == 'a') {
                flushAnchor();
              }
            default:
              _popMatching(styleStack, const {'noop'});
          }
        }
        continue;
      }
    }

    final nextTag = trimmedHtml.indexOf('<', i);
    final rawChunk = nextTag == -1
        ? trimmedHtml.substring(i)
        : trimmedHtml.substring(i, nextTag);
    i = nextTag == -1 ? len : nextTag;

    if (hiddenDepth > 0) {
      continue;
    }

    final decoded = decodeBasicHtmlEntities(rawChunk);
    if (decoded.isEmpty) {
      continue;
    }

    if (activeAnchorStrongCode != null || activeAnchorBibleUri != null) {
      anchorBuffer.write(decoded);
      continue;
    }

    if (justClosedStrong && _startsWithAlphaNum(decoded)) {
      pushSegment(text: ' ', kind: VerseSegmentKind.text);
    }
    justClosedStrong = false;

    pushSegment(
      text: decoded,
      kind: footnoteDepth > 0
          ? VerseSegmentKind.footnote
          : VerseSegmentKind.text,
    );
  }

  if (activeAnchorStrongCode != null || activeAnchorBibleUri != null) {
    flushAnchor();
  }

  if (segments.isEmpty && fallbackPlainText.isNotEmpty) {
    return ParsedVerseRichHtml(
      segments: <VerseRichSegment>[
        VerseRichSegment(
          start: 0,
          end: fallbackPlainText.length,
          text: fallbackPlainText,
          kind: VerseSegmentKind.text,
        ),
      ],
      renderedText: fallbackPlainText,
    );
  }

  return ParsedVerseRichHtml(
    segments: List<VerseRichSegment>.unmodifiable(segments),
    renderedText: buffer.toString(),
  );
}

String? _extractAttr(RegExp pattern, String attrs) {
  final match = pattern.firstMatch(attrs);
  if (match == null) {
    return null;
  }
  final raw = match.group(1) ?? match.group(2) ?? match.group(3);
  if (raw == null) {
    return null;
  }
  return decodeBasicHtmlEntities(raw.trim());
}

bool _startsWithAlphaNum(String text) =>
    text.isNotEmpty && _alphaNumCharRegex.hasMatch(text[0]);

String? _popMatching(List<String> stack, Set<String> targets) {
  for (var idx = stack.length - 1; idx >= 0; idx--) {
    if (targets.contains(stack[idx])) {
      return stack.removeAt(idx);
    }
  }
  return null;
}
