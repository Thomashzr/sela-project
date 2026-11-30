import 'package:flutter/foundation.dart';

import '../../../shared/utils/spanish_text_utils.dart';

/// Metadatos de un libro canónico de la Biblia en español con numeración MyBible (`10`..`730`).
@immutable
class CanonicalBibleBook {
  /// Número estándar MyBible (`10` = Génesis .. `730` = Apocalipsis).
  final int bookNumber;

  /// Nombre canónico en español con tildes (ej. `"1 Corintios"`, `"Génesis"`).
  final String name;

  /// Abreviatura corta en español (ej. `"1 Cor"`, `"Gén"`).
  final String shortName;

  /// Testamento (`'AT'` o `'NT'`).
  final String testament;

  /// Cantidad estándar de capítulos.
  final int chapterCount;

  /// Alias normalizados (minúsculas, sin tildes).
  final List<String> aliases;

  const CanonicalBibleBook({
    required this.bookNumber,
    required this.name,
    required this.shortName,
    required this.testament,
    required this.chapterCount,
    required this.aliases,
  });
}

/// Primer `bookNumber` del Nuevo Testamento en MyBible (Mateo = 470).
const int newTestamentStartBookNumber = 470;

/// Catálogo completo de los 66 libros canónicos en orden bíblico (MyBible `10`..`730`).
const List<CanonicalBibleBook> canonicalBibleBooks = <CanonicalBibleBook>[
  // --- Antiguo Testamento (39 libros) ---
  CanonicalBibleBook(
    bookNumber: 10,
    name: 'Génesis',
    shortName: 'Gén',
    testament: 'AT',
    chapterCount: 50,
    aliases: ['genesis', 'gen', 'gn', 'ge'],
  ),
  CanonicalBibleBook(
    bookNumber: 20,
    name: 'Éxodo',
    shortName: 'Éxo',
    testament: 'AT',
    chapterCount: 40,
    aliases: ['exodo', 'exo', 'ex'],
  ),
  CanonicalBibleBook(
    bookNumber: 30,
    name: 'Levítico',
    shortName: 'Lev',
    testament: 'AT',
    chapterCount: 27,
    aliases: ['levitico', 'lev', 'lv', 'le'],
  ),
  CanonicalBibleBook(
    bookNumber: 40,
    name: 'Números',
    shortName: 'Núm',
    testament: 'AT',
    chapterCount: 36,
    aliases: ['numeros', 'num', 'nm', 'nu'],
  ),
  CanonicalBibleBook(
    bookNumber: 50,
    name: 'Deuteronomio',
    shortName: 'Deut',
    testament: 'AT',
    chapterCount: 34,
    aliases: ['deuteronomio', 'deut', 'deu', 'dt', 'de'],
  ),
  CanonicalBibleBook(
    bookNumber: 60,
    name: 'Josué',
    shortName: 'Jos',
    testament: 'AT',
    chapterCount: 24,
    aliases: ['josue', 'jos', 'js'],
  ),
  CanonicalBibleBook(
    bookNumber: 70,
    name: 'Jueces',
    shortName: 'Jue',
    testament: 'AT',
    chapterCount: 21,
    aliases: ['jueces', 'juec', 'jue', 'jc', 'jg'],
  ),
  CanonicalBibleBook(
    bookNumber: 80,
    name: 'Rut',
    shortName: 'Rut',
    testament: 'AT',
    chapterCount: 4,
    aliases: ['rut', 'ruth', 'rt', 'ru'],
  ),
  CanonicalBibleBook(
    bookNumber: 90,
    name: '1 Samuel',
    shortName: '1 Sam',
    testament: 'AT',
    chapterCount: 31,
    aliases: ['1 samuel', '1 sam', '1 sa', '1 sm', '1 s'],
  ),
  CanonicalBibleBook(
    bookNumber: 100,
    name: '2 Samuel',
    shortName: '2 Sam',
    testament: 'AT',
    chapterCount: 24,
    aliases: ['2 samuel', '2 sam', '2 sa', '2 sm', '2 s'],
  ),
  CanonicalBibleBook(
    bookNumber: 110,
    name: '1 Reyes',
    shortName: '1 Rey',
    testament: 'AT',
    chapterCount: 22,
    aliases: ['1 reyes', '1 rey', '1 re', '1 r', '1 ry'],
  ),
  CanonicalBibleBook(
    bookNumber: 120,
    name: '2 Reyes',
    shortName: '2 Rey',
    testament: 'AT',
    chapterCount: 25,
    aliases: ['2 reyes', '2 rey', '2 re', '2 r', '2 ry'],
  ),
  CanonicalBibleBook(
    bookNumber: 130,
    name: '1 Crónicas',
    shortName: '1 Cró',
    testament: 'AT',
    chapterCount: 29,
    aliases: ['1 cronicas', '1 cron', '1 cro', '1 cr'],
  ),
  CanonicalBibleBook(
    bookNumber: 140,
    name: '2 Crónicas',
    shortName: '2 Cró',
    testament: 'AT',
    chapterCount: 36,
    aliases: ['2 cronicas', '2 cron', '2 cro', '2 cr'],
  ),
  CanonicalBibleBook(
    bookNumber: 150,
    name: 'Esdras',
    shortName: 'Esd',
    testament: 'AT',
    chapterCount: 10,
    aliases: ['esdras', 'esdr', 'esd', 'ezr'],
  ),
  CanonicalBibleBook(
    bookNumber: 160,
    name: 'Nehemías',
    shortName: 'Neh',
    testament: 'AT',
    chapterCount: 13,
    aliases: ['nehemias', 'neh', 'ne'],
  ),
  CanonicalBibleBook(
    bookNumber: 190,
    name: 'Ester',
    shortName: 'Est',
    testament: 'AT',
    chapterCount: 10,
    aliases: ['ester', 'esther', 'est', 'et'],
  ),
  CanonicalBibleBook(
    bookNumber: 220,
    name: 'Job',
    shortName: 'Job',
    testament: 'AT',
    chapterCount: 42,
    aliases: ['job', 'jb'],
  ),
  CanonicalBibleBook(
    bookNumber: 230,
    name: 'Salmos',
    shortName: 'Sal',
    testament: 'AT',
    chapterCount: 150,
    aliases: ['salmos', 'salmo', 'salm', 'sal', 'sl', 'ps'],
  ),
  CanonicalBibleBook(
    bookNumber: 240,
    name: 'Proverbios',
    shortName: 'Prov',
    testament: 'AT',
    chapterCount: 31,
    aliases: ['proverbios', 'proverbio', 'prov', 'pro', 'prv', 'pr'],
  ),
  CanonicalBibleBook(
    bookNumber: 250,
    name: 'Eclesiastés',
    shortName: 'Ecl',
    testament: 'AT',
    chapterCount: 12,
    aliases: ['eclesiastes', 'ecles', 'ecl', 'ec', 'cohelet', 'qoh'],
  ),
  CanonicalBibleBook(
    bookNumber: 260,
    name: 'Cantares',
    shortName: 'Cant',
    testament: 'AT',
    chapterCount: 8,
    aliases: [
      'cantares',
      'cantar de los cantares',
      'cantar',
      'cant',
      'cnt',
      'can',
      'ct',
      'ca',
    ],
  ),
  CanonicalBibleBook(
    bookNumber: 290,
    name: 'Isaías',
    shortName: 'Isa',
    testament: 'AT',
    chapterCount: 66,
    aliases: ['isaias', 'isa', 'is'],
  ),
  CanonicalBibleBook(
    bookNumber: 300,
    name: 'Jeremías',
    shortName: 'Jer',
    testament: 'AT',
    chapterCount: 52,
    aliases: ['jeremias', 'jer', 'jr', 'je'],
  ),
  CanonicalBibleBook(
    bookNumber: 310,
    name: 'Lamentaciones',
    shortName: 'Lam',
    testament: 'AT',
    chapterCount: 5,
    aliases: ['lamentaciones', 'lam', 'lm', 'la'],
  ),
  CanonicalBibleBook(
    bookNumber: 330,
    name: 'Ezequiel',
    shortName: 'Eze',
    testament: 'AT',
    chapterCount: 48,
    aliases: ['ezequiel', 'ezeq', 'eze', 'ezq', 'ez'],
  ),
  CanonicalBibleBook(
    bookNumber: 340,
    name: 'Daniel',
    shortName: 'Dan',
    testament: 'AT',
    chapterCount: 12,
    aliases: ['daniel', 'dan', 'dn', 'da'],
  ),
  CanonicalBibleBook(
    bookNumber: 350,
    name: 'Oseas',
    shortName: 'Ose',
    testament: 'AT',
    chapterCount: 14,
    aliases: ['oseas', 'ose', 'os'],
  ),
  CanonicalBibleBook(
    bookNumber: 360,
    name: 'Joel',
    shortName: 'Joel',
    testament: 'AT',
    chapterCount: 3,
    aliases: ['joel', 'joe', 'jl'],
  ),
  CanonicalBibleBook(
    bookNumber: 370,
    name: 'Amós',
    shortName: 'Amós',
    testament: 'AT',
    chapterCount: 9,
    aliases: ['amos', 'amo', 'am'],
  ),
  CanonicalBibleBook(
    bookNumber: 380,
    name: 'Abdías',
    shortName: 'Abd',
    testament: 'AT',
    chapterCount: 1,
    aliases: ['abdias', 'abd', 'ab', 'ob'],
  ),
  CanonicalBibleBook(
    bookNumber: 390,
    name: 'Jonás',
    shortName: 'Jon',
    testament: 'AT',
    chapterCount: 4,
    aliases: ['jonas', 'jon', 'jnh'],
  ),
  CanonicalBibleBook(
    bookNumber: 400,
    name: 'Miqueas',
    shortName: 'Miq',
    testament: 'AT',
    chapterCount: 7,
    aliases: ['miqueas', 'miq', 'mq', 'mi'],
  ),
  CanonicalBibleBook(
    bookNumber: 410,
    name: 'Nahúm',
    shortName: 'Nah',
    testament: 'AT',
    chapterCount: 3,
    aliases: ['nahum', 'nah', 'nh', 'na'],
  ),
  CanonicalBibleBook(
    bookNumber: 420,
    name: 'Habacuc',
    shortName: 'Hab',
    testament: 'AT',
    chapterCount: 3,
    aliases: ['habacuc', 'hab', 'ha'],
  ),
  CanonicalBibleBook(
    bookNumber: 430,
    name: 'Sofonías',
    shortName: 'Sof',
    testament: 'AT',
    chapterCount: 3,
    aliases: ['sofonias', 'sof', 'sf', 'so'],
  ),
  CanonicalBibleBook(
    bookNumber: 440,
    name: 'Hageo',
    shortName: 'Hag',
    testament: 'AT',
    chapterCount: 2,
    aliases: ['hageo', 'hag', 'hg', 'ageo', 'ag'],
  ),
  CanonicalBibleBook(
    bookNumber: 450,
    name: 'Zacarías',
    shortName: 'Zac',
    testament: 'AT',
    chapterCount: 14,
    aliases: ['zacarias', 'zac', 'zc', 'za'],
  ),
  CanonicalBibleBook(
    bookNumber: 460,
    name: 'Malaquías',
    shortName: 'Mal',
    testament: 'AT',
    chapterCount: 4,
    aliases: ['malaquias', 'mal', 'ml'],
  ),
  // --- Nuevo Testamento (27 libros) ---
  CanonicalBibleBook(
    bookNumber: 470,
    name: 'Mateo',
    shortName: 'Mat',
    testament: 'NT',
    chapterCount: 28,
    aliases: ['mateo', 'mat', 'mt'],
  ),
  CanonicalBibleBook(
    bookNumber: 480,
    name: 'Marcos',
    shortName: 'Mar',
    testament: 'NT',
    chapterCount: 16,
    aliases: ['marcos', 'marc', 'mar', 'mr', 'mc', 'mk'],
  ),
  CanonicalBibleBook(
    bookNumber: 490,
    name: 'Lucas',
    shortName: 'Luc',
    testament: 'NT',
    chapterCount: 24,
    aliases: ['lucas', 'luc', 'lc', 'lu', 'lk'],
  ),
  CanonicalBibleBook(
    bookNumber: 500,
    name: 'Juan',
    shortName: 'Jn',
    testament: 'NT',
    chapterCount: 21,
    aliases: ['juan', 'jua', 'jn'],
  ),
  CanonicalBibleBook(
    bookNumber: 510,
    name: 'Hechos',
    shortName: 'Hch',
    testament: 'NT',
    chapterCount: 28,
    aliases: [
      'hechos',
      'hechos de los apostoles',
      'hchs',
      'hch',
      'hech',
      'hec',
      'hc',
      'act',
    ],
  ),
  CanonicalBibleBook(
    bookNumber: 520,
    name: 'Romanos',
    shortName: 'Rom',
    testament: 'NT',
    chapterCount: 16,
    aliases: ['romanos', 'rom', 'rm', 'ro'],
  ),
  CanonicalBibleBook(
    bookNumber: 530,
    name: '1 Corintios',
    shortName: '1 Cor',
    testament: 'NT',
    chapterCount: 16,
    aliases: ['1 corintios', '1 cor', '1 co'],
  ),
  CanonicalBibleBook(
    bookNumber: 540,
    name: '2 Corintios',
    shortName: '2 Cor',
    testament: 'NT',
    chapterCount: 13,
    aliases: ['2 corintios', '2 cor', '2 co'],
  ),
  CanonicalBibleBook(
    bookNumber: 550,
    name: 'Gálatas',
    shortName: 'Gál',
    testament: 'NT',
    chapterCount: 6,
    aliases: ['galatas', 'gal', 'gl', 'ga'],
  ),
  CanonicalBibleBook(
    bookNumber: 560,
    name: 'Efesios',
    shortName: 'Efe',
    testament: 'NT',
    chapterCount: 6,
    aliases: ['efesios', 'efe', 'ef'],
  ),
  CanonicalBibleBook(
    bookNumber: 570,
    name: 'Filipenses',
    shortName: 'Fil',
    testament: 'NT',
    chapterCount: 4,
    aliases: ['filipenses', 'filip', 'fil', 'flp', 'fp', 'fi'],
  ),
  CanonicalBibleBook(
    bookNumber: 580,
    name: 'Colosenses',
    shortName: 'Col',
    testament: 'NT',
    chapterCount: 4,
    aliases: ['colosenses', 'col', 'cl'],
  ),
  CanonicalBibleBook(
    bookNumber: 590,
    name: '1 Tesalonicenses',
    shortName: '1 Tes',
    testament: 'NT',
    chapterCount: 5,
    aliases: ['1 tesalonicenses', '1 tes', '1 ts', '1 te'],
  ),
  CanonicalBibleBook(
    bookNumber: 600,
    name: '2 Tesalonicenses',
    shortName: '2 Tes',
    testament: 'NT',
    chapterCount: 3,
    aliases: ['2 tesalonicenses', '2 tes', '2 ts', '2 te'],
  ),
  CanonicalBibleBook(
    bookNumber: 610,
    name: '1 Timoteo',
    shortName: '1 Tim',
    testament: 'NT',
    chapterCount: 6,
    aliases: ['1 timoteo', '1 tim', '1 tm', '1 ti'],
  ),
  CanonicalBibleBook(
    bookNumber: 620,
    name: '2 Timoteo',
    shortName: '2 Tim',
    testament: 'NT',
    chapterCount: 4,
    aliases: ['2 timoteo', '2 tim', '2 tm', '2 ti'],
  ),
  CanonicalBibleBook(
    bookNumber: 630,
    name: 'Tito',
    shortName: 'Tit',
    testament: 'NT',
    chapterCount: 3,
    aliases: ['tito', 'tit', 'tt', 'ti'],
  ),
  CanonicalBibleBook(
    bookNumber: 640,
    name: 'Filemón',
    shortName: 'Flm',
    testament: 'NT',
    chapterCount: 1,
    aliases: ['filemon', 'film', 'flm', 'fln', 'fm', 'phm'],
  ),
  CanonicalBibleBook(
    bookNumber: 650,
    name: 'Hebreos',
    shortName: 'Heb',
    testament: 'NT',
    chapterCount: 13,
    aliases: ['hebreos', 'hebr', 'heb', 'hb', 'he'],
  ),
  CanonicalBibleBook(
    bookNumber: 660,
    name: 'Santiago',
    shortName: 'Sant',
    testament: 'NT',
    chapterCount: 5,
    aliases: ['santiago', 'sant', 'stgo', 'stg', 'snt', 'sgo', 'st', 'jas'],
  ),
  CanonicalBibleBook(
    bookNumber: 670,
    name: '1 Pedro',
    shortName: '1 Ped',
    testament: 'NT',
    chapterCount: 5,
    aliases: ['1 pedro', '1 ped', '1 pd', '1 pe', '1 p'],
  ),
  CanonicalBibleBook(
    bookNumber: 680,
    name: '2 Pedro',
    shortName: '2 Ped',
    testament: 'NT',
    chapterCount: 3,
    aliases: ['2 pedro', '2 ped', '2 pd', '2 pe', '2 p'],
  ),
  CanonicalBibleBook(
    bookNumber: 690,
    name: '1 Juan',
    shortName: '1 Jn',
    testament: 'NT',
    chapterCount: 5,
    aliases: ['1 juan', '1 jua', '1 jn'],
  ),
  CanonicalBibleBook(
    bookNumber: 700,
    name: '2 Juan',
    shortName: '2 Jn',
    testament: 'NT',
    chapterCount: 1,
    aliases: ['2 juan', '2 jua', '2 jn'],
  ),
  CanonicalBibleBook(
    bookNumber: 710,
    name: '3 Juan',
    shortName: '3 Jn',
    testament: 'NT',
    chapterCount: 1,
    aliases: ['3 juan', '3 jua', '3 jn'],
  ),
  CanonicalBibleBook(
    bookNumber: 720,
    name: 'Judas',
    shortName: 'Jud',
    testament: 'NT',
    chapterCount: 1,
    aliases: ['judas', 'jud', 'jd'],
  ),
  CanonicalBibleBook(
    bookNumber: 730,
    name: 'Apocalipsis',
    shortName: 'Apoc',
    testament: 'NT',
    chapterCount: 22,
    aliases: ['apocalipsis', 'apoc', 'apo', 'ap', 'revelacion', 'rev'],
  ),
];

/// Busca un libro canónico por su número MyBible (`10`..`730`).
CanonicalBibleBook? findCanonicalBookByNumber(int? bookNumber) {
  if (bookNumber == null) {
    return null;
  }
  for (final book in canonicalBibleBooks) {
    if (book.bookNumber == bookNumber) {
      return book;
    }
  }
  return null;
}

/// Normaliza prefijos ordinales comunes en español (`1ª`, `1ra`, `primera`, `i `) -> `1 `.
String _normalizeBookQueryPrefix(String input) {
  var normalized = normalizeSpanishSearchText(input);
  if (normalized.isEmpty) {
    return '';
  }

  // Quitar "de " tras ordinales: "1a de cor" -> "1a cor".
  normalized = normalized
      .replaceFirst(
        RegExp(r'^(1|i|1a|1ra|1o|primera|primer)\s+(?:de\s+)?'),
        '1 ',
      )
      .replaceFirst(
        RegExp(r'^(2|ii|2a|2da|2o|segunda|segundo)\s+(?:de\s+)?'),
        '2 ',
      )
      .replaceFirst(
        RegExp(r'^(3|iii|3a|3ra|3o|tercera|tercer)\s+(?:de\s+)?'),
        '3 ',
      )
      .replaceFirst(RegExp(r'^1(?:a|ra|o|ª)?(?=[a-z])'), '1 ')
      .replaceFirst(RegExp(r'^2(?:a|da|o|ª)?(?=[a-z])'), '2 ')
      .replaceFirst(RegExp(r'^3(?:a|ra|o|ª)?(?=[a-z])'), '3 ');

  return normalized.trim();
}

/// Sugiere libros bíblicos al escribir prefijos o abreviaturas en español
/// (ej. `"1 co"` -> `"1 Corintios"`, `"jn"` -> `"Juan"`, `"ap"` -> `"Apocalipsis"`).
List<CanonicalBibleBook> suggestBibleBooks(
  String rawInput, {
  String? testamentFilter,
  int limit = 6,
}) {
  final normalized = _normalizeBookQueryPrefix(rawInput);
  if (normalized.length < 2) {
    return const <CanonicalBibleBook>[];
  }
  // Si ya contiene números de capítulo/versículo (ej. "jn 3:16" o "juan 3"), no sugerir libros.
  if (RegExp(r'\s\d|:').hasMatch(normalized)) {
    return const <CanonicalBibleBook>[];
  }
  // Exigir al menos una letra para evitar ruido con dígitos sueltos.
  if (!RegExp(r'[a-z]').hasMatch(normalized)) {
    return const <CanonicalBibleBook>[];
  }

  final scored = <(int score, CanonicalBibleBook book)>[];
  for (final book in canonicalBibleBooks) {
    if (testamentFilter != null && book.testament != testamentFilter) {
      continue;
    }

    final normalizedName = normalizeSpanishSearchText(book.name);
    var bestScore = 999;

    if (normalizedName == normalized || book.aliases.contains(normalized)) {
      bestScore = 0;
    } else if (normalizedName.startsWith(normalized)) {
      bestScore = 1;
    } else if (book.aliases.any((alias) => alias.startsWith(normalized))) {
      bestScore = 2;
    } else if (normalizedName.contains(normalized)) {
      bestScore = 3;
    }

    if (bestScore < 999) {
      scored.add((bestScore, book));
    }
  }

  scored.sort((a, b) {
    final scoreCmp = a.$1.compareTo(b.$1);
    if (scoreCmp != 0) {
      return scoreCmp;
    }
    return a.$2.bookNumber.compareTo(b.$2.bookNumber);
  });

  return scored.take(limit).map((entry) => entry.$2).toList(growable: false);
}
