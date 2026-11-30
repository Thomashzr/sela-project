---
name: flutter-performance-optimization
description: Técnicas de optimización de rendimiento, fluidez de scroll y memoria en Flutter Desktop con Riverpod, multi_split_view y HTML/PDF.
---
# Skill: Flutter Performance Optimization (Sela Desktop)

1. **Listas virtualizadas:** Usar `ListView.builder` o `SliverList.builder` en Biblia (Salmo 119), Favoritos/Resaltados, Búsqueda y Diccionario.
2. **Scroll-sync sin jank:** Debounce de `150ms–200ms` al detectar el versículo superior visible; actualizar `viewportVerse` solo si cambió el número de versículo.
3. **Aislamiento de repintado:** Envolver cada panel de `multi_split_view` en `RepaintBoundary`.
4. **Riverpod granular:** Usar `ref.watch(provider.select((s) => s.campo))` y `const` constructors.
5. **Renderizado HTML y ciclo de vida:** Aislar `HtmlWidget` en sub-widgets dedicados; liberar siempre `ScrollController`, `TextEditingController`, `FocusNode` y `Timer` en `dispose()`.
6. **i18n estático:** Usar `flutter_localizations` + `gen-l10n` (archivos `.arb` compilados, cero parseo JSON en runtime).
