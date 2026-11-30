/// Normaliza texto en español para búsquedas y autocompletado sin sensibilidad
/// a tildes, diéresis, ñ ni mayúsculas/minúsculas.
String normalizeSpanishSearchText(String input) {
  final trimmed = input.trim().toLowerCase();
  if (trimmed.isEmpty) {
    return '';
  }

  final buffer = StringBuffer();
  var previousWasSpace = false;

  for (final rune in trimmed.runes) {
    final mapped = switch (rune) {
      0x00E1 || 0x00E0 || 0x00E4 || 0x00E2 => 'a', // á à ä â
      0x00E9 || 0x00E8 || 0x00EB || 0x00EA => 'e', // é è ë ê
      0x00ED || 0x00EC || 0x00EF || 0x00EE => 'i', // í ì ï î
      0x00F3 || 0x00F2 || 0x00F6 || 0x00F4 => 'o', // ó ò ö ô
      0x00FA || 0x00F9 || 0x00FC || 0x00FB => 'u', // ú ù ü û
      0x00F1 => 'n', // ñ
      _ => String.fromCharCode(rune),
    };

    final isWhitespace = mapped == ' ' || mapped == '\t' || mapped == '\n';
    if (isWhitespace) {
      if (!previousWasSpace && buffer.isNotEmpty) {
        buffer.write(' ');
        previousWasSpace = true;
      }
    } else {
      buffer.write(mapped);
      previousWasSpace = false;
    }
  }

  return buffer.toString().trim();
}
