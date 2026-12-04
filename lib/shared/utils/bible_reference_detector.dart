import '../../features/search/providers/bible_books_catalog.dart';
import 'spanish_text_utils.dart';

/// Resultado de detectar una referencia bíblica en texto libre en español.
class DetectedBibleReference {
  /// Índice inicial inclusive en el texto fuente.
  final int start;

  /// Índice final exclusivo en el texto fuente.
  final int end;

  /// Subcadena exacta tal como aparece en el texto fuente.
  final String matchedText;

  /// Número estándar MyBible (`10`..`730`).
  final int bookNumber;

  /// Nombre canónico del libro en español.
  final String bookName;

  /// Capítulo resuelto (base 1).
  final int chapter;

  /// Versículo inicial resuelto (`null` si la cita refiere solo al capítulo).
  final int? verseStart;

  /// Versículo final resuelto si hay rango (`null` si no aplica).
  final int? verseEnd;

  const DetectedBibleReference({
    required this.start,
    required this.end,
    required this.matchedText,
    required this.bookNumber,
    required this.bookName,
    required this.chapter,
    this.verseStart,
    this.verseEnd,
  });

  /// URI interna `bible://ref/...` para navegación y menús contextuales.
  String get uri {
    if (verseStart != null && verseStart! > 0) {
      if (verseEnd != null && verseEnd! > verseStart!) {
        return 'bible://ref/$bookNumber/$chapter/$verseStart-$verseEnd';
      }
      return 'bible://ref/$bookNumber/$chapter/$verseStart';
    }
    return 'bible://ref/$bookNumber/$chapter';
  }

  /// Etiqueta legible normalizada (ej. `"Juan 3:16"`, `"1 Corintios 13:4-7"`).
  String get normalizedLabel => formatBibleReferenceLabel(
    bookNumber: bookNumber,
    chapter: chapter,
    verseStart: verseStart,
    verseEnd: verseEnd,
    fallbackLabel: matchedText,
  );
}

/// Resultado de detectar una palabra o código Strong bajo el cursor o selección.
class DetectedWordTarget {
  /// Texto visible limpio (ej. `"amó"` o `"G2316"`).
  final String displayWord;

  /// Término normalizado listo para consultar el diccionario (ej. `"G2316"` o `"amó"`).
  final String normalizedQuery;

  /// Indica si el término corresponde a un código Strong (`G...` o `H...`).
  final bool isStrongCode;

  const DetectedWordTarget({
    required this.displayWord,
    required this.normalizedQuery,
    required this.isStrongCode,
  });
}

const Set<String> _ambiguousLowercaseStopwords = <String>{
  'de',
  'la',
  'mi',
  'he',
  'ha',
  'os',
  'so',
  'le',
  'ex',
  'es',
  'ca',
  'ti',
  'na',
  'ne',
  'am',
  'is',
};

const Set<String> _ambiguousChapterOnlyWords = <String>{
  'amo',
  'mar',
  'mal',
  'pro',
  'can',
  'est',
  'act',
};

final RegExp _citationCandidateRegex = RegExp(
  r'(?:(?:[123](?:[ªº°]|ra|da|er|ro|do|a|o)?\s*(?:de\s+)?|(?:I{1,3}|Primera|Segunda|Tercera|Primer|Segundo|Tercer)\s+(?:de\s+)?)?(?:Cantar\s+de\s+los\s+Cantares|Hechos\s+de\s+los\s+Ap[oó]stoles|[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]{2,16}\.?))\s+\d{1,3}(?:(?:\s*:\s*|[.,])\d{1,3}(?:\s*[-–—]\s*\d{1,3})?|\s*[-–—]\s*\d{1,3})?',
  caseSensitive: false,
);

final RegExp _strongCodeRegex = RegExp(
  r'^(?:strong://)?([GH])0*(\d{1,5})$',
  caseSensitive: false,
);

final RegExp _wordCharRegex = RegExp(r'[A-Za-zÁÉÍÓÚÜÑáéíóúüñ0-9_-]');
final RegExp _alphaNumRegex = RegExp(r'[A-Za-zÁÉÍÓÚÜÑáéíóúüñ0-9]');
final RegExp _edgePunctuationRegex = RegExp(
  r'^[\s,.;:¿?¡!«»"\x27()\[\]{}—–\-•·]+|[\s,.;:¿?¡!«»"\x27()\[\]{}—–\-•·]+$',
);

Map<String, CanonicalBibleBook>? _cachedAliasIndex;

Map<String, CanonicalBibleBook> _aliasIndex() {
  return _cachedAliasIndex ??= _buildAliasIndex();
}

Map<String, CanonicalBibleBook> _buildAliasIndex() {
  final map = <String, CanonicalBibleBook>{};
  for (final book in canonicalBibleBooks) {
    final normalizedName = normalizeSpanishSearchText(book.name);
    if (normalizedName.isNotEmpty) {
      map[normalizedName] = book;
    }
    final normalizedShort = normalizeSpanishSearchText(
      book.shortName.replaceAll('.', ' '),
    );
    if (normalizedShort.isNotEmpty) {
      map[normalizedShort] = book;
    }
    for (final alias in book.aliases) {
      final normalizedAlias = normalizeSpanishSearchText(alias);
      if (normalizedAlias.isNotEmpty) {
        map[normalizedAlias] = book;
      }
    }
  }
  return map;
}

/// Formatea una referencia bíblica legible a partir del catálogo canónico en español.
String formatBibleReferenceLabel({
  required int bookNumber,
  required int chapter,
  int? verseStart,
  int? verseEnd,
  String? fallbackLabel,
}) {
  final book = findCanonicalBookByNumber(bookNumber);
  final bookLabel = book?.name ??
      (fallbackLabel != null && fallbackLabel.trim().isNotEmpty
          ? fallbackLabel.trim()
          : 'Libro $bookNumber');
  if (book == null &&
      fallbackLabel != null &&
      fallbackLabel.trim().isNotEmpty) {
    return fallbackLabel.trim();
  }
  if (verseStart != null && verseStart > 0) {
    if (verseEnd != null && verseEnd > verseStart) {
      return '$bookLabel $chapter:$verseStart-$verseEnd';
    }
    return '$bookLabel $chapter:$verseStart';
  }
  return '$bookLabel $chapter';
}

/// Normaliza un código Strong (`G02316` -> `G2316`, `h430` -> `H430`) o devuelve `null` si no es Strong.
String? normalizeStrongCode(String raw) {
  final cleaned = raw.trim().replaceAll(_edgePunctuationRegex, '');
  if (cleaned.isEmpty) {
    return null;
  }
  final match = _strongCodeRegex.firstMatch(cleaned);
  if (match == null) {
    return null;
  }
  final prefix = match.group(1)!.toUpperCase();
  final digits = int.tryParse(match.group(2)!);
  if (digits == null || digits <= 0) {
    return null;
  }
  return '$prefix$digits';
}

/// Indica si [raw] corresponde a un código Strong (`G...` / `H...` / `strong://...`).
bool isStrongCode(String raw) => normalizeStrongCode(raw) != null;

/// Limpia signos de puntuación periféricos de una palabra para consultar el diccionario.
String sanitizeWordForDictionary(String raw) {
  final strong = normalizeStrongCode(raw);
  if (strong != null) {
    return strong;
  }
  return raw.trim().replaceAll(_edgePunctuationRegex, '').trim();
}

/// Convierte un texto seleccionado o palabra suelta en un [DetectedWordTarget] listo para diccionario.
DetectedWordTarget? buildWordTargetFromRaw(String raw) {
  final strong = normalizeStrongCode(raw);
  if (strong != null) {
    return DetectedWordTarget(
      displayWord: strong,
      normalizedQuery: strong,
      isStrongCode: true,
    );
  }
  final cleaned = sanitizeWordForDictionary(raw);
  if (cleaned.isEmpty || !_alphaNumRegex.hasMatch(cleaned)) {
    return null;
  }
  return DetectedWordTarget(
    displayWord: cleaned,
    normalizedQuery: cleaned,
    isStrongCode: false,
  );
}

/// Extrae la palabra bajo el índice [offset] dentro de [text].
({int start, int end, String word})? extractWordRangeAtOffset(
  String text,
  int offset,
) {
  if (text.isEmpty || offset < 0 || offset >= text.length) {
    return null;
  }

  var anchor = offset;
  if (!_isWordChar(text[anchor])) {
    if (anchor > 0 && _isWordChar(text[anchor - 1])) {
      anchor -= 1;
    } else {
      return null;
    }
  }

  var start = anchor;
  while (start > 0 && _isWordChar(text[start - 1])) {
    start -= 1;
  }

  var end = anchor + 1;
  while (end < text.length && _isWordChar(text[end])) {
    end += 1;
  }

  while (start < end && (text[start] == '-' || text[start] == '_')) {
    start += 1;
  }
  while (end > start && (text[end - 1] == '-' || text[end - 1] == '_')) {
    end -= 1;
  }

  if (start >= end) {
    return null;
  }

  final rawWord = text.substring(start, end);
  if (!_alphaNumRegex.hasMatch(rawWord)) {
    return null;
  }
  return (start: start, end: end, word: rawWord);
}

bool _isWordChar(String ch) => _wordCharRegex.hasMatch(ch);

/// Detecta citas bíblicas en español escritas en texto plano (ej. `"Jn 3:16"`,
/// `"1 Corintios 13:4-7"`, `"Sal. 23"`, `"Judas 24"`), evitando falsos positivos
/// con palabras comunes en español (`"de 10:30"`, `"la 3"`, `"el mar 3"`).
List<DetectedBibleReference> detectBibleReferencesInText(String text) {
  if (text.trim().isEmpty) {
    return const <DetectedBibleReference>[];
  }

  final results = <DetectedBibleReference>[];
  var cursor = 0;

  while (cursor < text.length) {
    final match = _citationCandidateRegex.matchAsPrefix(text, cursor) ??
        _findNextMatch(text, cursor);
    if (match == null) {
      break;
    }

    final absStart = match.start;
    final absEnd = match.end;
    final candidate = match.group(0)!;

    final prevOk = absStart == 0 || !_isAlphaNum(text[absStart - 1]);
    final nextOk = absEnd >= text.length ||
        (!_isAlphaNum(text[absEnd]) && text[absEnd] != ':');

    if (prevOk && nextOk && !_isAmbiguousProseFalsePositive(candidate)) {
      final parsed = _parseDetectedCandidate(candidate);
      if (parsed != null) {
        results.add(
          DetectedBibleReference(
            start: absStart,
            end: absEnd,
            matchedText: candidate,
            bookNumber: parsed.book.bookNumber,
            bookName: parsed.book.name,
            chapter: parsed.chapter,
            verseStart: parsed.verseStart,
            verseEnd: parsed.verseEnd,
          ),
        );
        cursor = absEnd;
        continue;
      }
    }

    cursor = _advancePastFirstToken(text, absStart, absEnd);
  }

  return results;
}

Match? _findNextMatch(String text, int startFrom) {
  for (final match in _citationCandidateRegex.allMatches(text, startFrom)) {
    return match;
  }
  return null;
}

bool _isAlphaNum(String ch) => _alphaNumRegex.hasMatch(ch);

int _advancePastFirstToken(String text, int absStart, int absEnd) {
  final slice = text.substring(absStart, absEnd);
  final wsIdx = slice.indexOf(RegExp(r'\s'));
  if (wsIdx > 0) {
    return absStart + wsIdx;
  }
  return absStart + 1;
}

bool _isAmbiguousProseFalsePositive(String candidate) {
  final split = _splitBookAndNumbers(candidate.trim());
  if (split == null) {
    return true;
  }

  final bookRaw = split.bookPart;
  final numRaw = split.numPart;
  final hasVerseSep =
      numRaw.contains(':') || numRaw.contains(',') || numRaw.contains('.');
  final hasBookDot = bookRaw.endsWith('.');
  final firstChar = bookRaw.isNotEmpty ? bookRaw[0] : '';
  final startsUpper =
      firstChar.isNotEmpty &&
      firstChar.toUpperCase() == firstChar &&
      firstChar.toLowerCase() != firstChar;
  final lowerBook = bookRaw.replaceAll(RegExp(r'\.$'), '').toLowerCase();

  if (_ambiguousLowercaseStopwords.contains(lowerBook) &&
      !startsUpper &&
      !hasBookDot) {
    return true;
  }

  if (!hasVerseSep) {
    final isNumberedBook =
        firstChar == '1' || firstChar == '2' || firstChar == '3';
    if (!isNumberedBook) {
      if (lowerBook.length <= 2 && !hasBookDot) {
        return true;
      }
      if (_ambiguousChapterOnlyWords.contains(lowerBook) &&
          !startsUpper &&
          !hasBookDot) {
        return true;
      }
    }
  }

  return false;
}

({CanonicalBibleBook book, int chapter, int? verseStart, int? verseEnd})?
_parseDetectedCandidate(String candidate) {
  final split = _splitBookAndNumbers(candidate.trim());
  if (split == null) {
    return null;
  }

  final normalizedBookKey = _normalizeBookKey(split.bookPart);
  if (normalizedBookKey == null) {
    return null;
  }

  final book = _aliasIndex()[normalizedBookKey];
  if (book == null) {
    return null;
  }

  final numeric = _parseNumericPortion(split.numPart, book);
  if (numeric == null) {
    return null;
  }

  return (
    book: book,
    chapter: numeric.chapter,
    verseStart: numeric.verseStart,
    verseEnd: numeric.verseEnd,
  );
}

({String bookPart, String numPart})? _splitBookAndNumbers(String trimmed) {
  var seenAlpha = false;
  int? splitIdx;

  for (var i = 0; i < trimmed.length; i++) {
    final code = trimmed.codeUnitAt(i);
    final isAsciiDigit = code >= 0x30 && code <= 0x39;
    if (isAsciiDigit) {
      if (seenAlpha) {
        splitIdx = i;
        break;
      }
    } else if (_isLetter(trimmed[i])) {
      seenAlpha = true;
    }
  }

  if (splitIdx == null) {
    return null;
  }

  final bookPart = trimmed.substring(0, splitIdx).trim();
  final numPart = trimmed.substring(splitIdx).trim();
  if (bookPart.isEmpty || numPart.isEmpty) {
    return null;
  }
  return (bookPart: bookPart, numPart: numPart);
}

bool _isLetter(String ch) => RegExp(r'[A-Za-zÁÉÍÓÚÜÑáéíóúüñ]').hasMatch(ch);

String? _normalizeBookKey(String raw) {
  var folded = raw
      .replaceAll('.', ' ')
      .replaceAll(RegExp(r'[ªº°]'), ' ');
  folded = normalizeSpanishSearchText(folded);
  if (folded.isEmpty) {
    return null;
  }

  final tokens = folded.split(' ').where((t) => t.isNotEmpty).toList();
  if (tokens.isEmpty) {
    return null;
  }

  final normalizedTokens = <String>[];
  var hasNumericPrefix = false;
  final first = tokens.first;
  var restStart = 1;

  switch (first) {
    case '1' || '1a' || '1ra' || '1o' || '1ro' || '1er':
      normalizedTokens.add('1');
      hasNumericPrefix = true;
    case '2' || '2a' || '2da' || '2o' || '2do':
      normalizedTokens.add('2');
      hasNumericPrefix = true;
    case '3' || '3a' || '3ra' || '3o' || '3ro' || '3er':
      normalizedTokens.add('3');
      hasNumericPrefix = true;
    case 'i' || 'primera' || 'primero' || 'primer' when tokens.length > 1:
      normalizedTokens.add('1');
      hasNumericPrefix = true;
    case 'ii' || 'segunda' || 'segundo' when tokens.length > 1:
      normalizedTokens.add('2');
      hasNumericPrefix = true;
    case 'iii' || 'tercera' || 'tercero' || 'tercer' when tokens.length > 1:
      normalizedTokens.add('3');
      hasNumericPrefix = true;
    default:
      final attached = RegExp(r'^([123])([a-z]+)$').firstMatch(first);
      if (attached != null) {
        normalizedTokens.add(attached.group(1)!);
        normalizedTokens.add(attached.group(2)!);
        hasNumericPrefix = true;
      } else {
        normalizedTokens.add(first);
      }
  }

  if (hasNumericPrefix &&
      normalizedTokens.length == 1 &&
      restStart < tokens.length - 1 &&
      tokens[restStart] == 'de') {
    restStart += 1;
  }

  if (restStart < tokens.length) {
    normalizedTokens.addAll(tokens.sublist(restStart));
  }

  return normalizedTokens.join(' ');
}

({int chapter, int? verseStart, int? verseEnd})? _parseNumericPortion(
  String numRaw,
  CanonicalBibleBook book,
) {
  final cleaned = numRaw
      .trim()
      .replaceAll(',', ':')
      .replaceAll('.', ':')
      .replaceAll(RegExp(r'[–—−]'), '-')
      .replaceAll(RegExp(r'\s*:\s*'), ':')
      .replaceAll(RegExp(r'\s*-\s*'), '-')
      .trim();

  if (cleaned.isEmpty) {
    return null;
  }

  if (cleaned.contains(':')) {
    final parts = cleaned.split(':');
    if (parts.length != 2) {
      return null;
    }
    final chapter = int.tryParse(parts[0]);
    if (chapter == null || chapter <= 0 || chapter > book.chapterCount) {
      return null;
    }
    final range = _parseVerseOrRange(parts[1]);
    if (range == null) {
      return null;
    }
    return (chapter: chapter, verseStart: range.start, verseEnd: range.end);
  }

  if (book.chapterCount == 1) {
    final range = _parseVerseOrRange(cleaned);
    if (range == null) {
      return null;
    }
    return (chapter: 1, verseStart: range.start, verseEnd: range.end);
  }

  if (cleaned.contains('-')) {
    return null;
  }
  final chapter = int.tryParse(cleaned);
  if (chapter == null || chapter <= 0 || chapter > book.chapterCount) {
    return null;
  }
  return (chapter: chapter, verseStart: null, verseEnd: null);
}

({int start, int? end})? _parseVerseOrRange(String raw) {
  if (raw.isEmpty) {
    return null;
  }
  if (raw.contains('-')) {
    final parts = raw.split('-');
    if (parts.length != 2) {
      return null;
    }
    final start = int.tryParse(parts[0]);
    final end = int.tryParse(parts[1]);
    if (start == null ||
        end == null ||
        start <= 0 ||
        end < start ||
        end > 176) {
      return null;
    }
    return (start: start, end: end);
  }

  final verse = int.tryParse(raw);
  if (verse == null || verse <= 0 || verse > 176) {
    return null;
  }
  return (start: verse, end: null);
}
