---
name: material3-desktop-ui
description: Sistema visual Material Design 3 moderno y limpio para Flutter Desktop en Sela (ColorScheme.fromSeed, superficies tonales, temas personalizables y legibilidad prolongada).
---
# Skill: Material Design 3 Desktop UI (Sela v1.1)

## Principios visuales
1. **Material 3 real con `ColorScheme.fromSeed`:**
   - Generar `light` y `dark` dinámicamente desde el `seedColor` elegido en Configuración (presets sobrios: Índigo, Salvia, Terracota, Pizarra, Azul Profundo, Ámbar y Grafito).
   - Usar `useMaterial3: true`.
2. **Jerarquía por superficies tonales (sin sombras pesadas):**
   - `NavigationRail`: `colorScheme.surfaceContainerLow`
   - Fondo del workspace / divisores: `colorScheme.surfaceContainer`
   - Superficie de lectura (Biblia, CBA, Editor): `colorScheme.surface` o `colorScheme.surfaceContainerLowest`
   - Tarjetas, menús contextuales, `Ctrl+K` y popover de diccionario: `colorScheme.surfaceContainerHigh` con borde sutil `colorScheme.outlineVariant`.
3. **Componentes Material 3 de escritorio:**
   - `NavigationRail` colapsable (Estudio, Favoritos y Resaltados, Sermones, Diccionario, Escuela Sabática, Tienda de Módulos, Configuración).
   - `SegmentedButton` y `FilterChip` para filtros y modo de tema/diccionario.
   - `FilledButton.tonal` / `IconButton.filledTonal` para acciones secundarias, `MenuAnchor` / `showMenu` para menús contextuales de click derecho.
4. **Legibilidad del texto bíblico:**
   - Alto contraste (`onSurface` sobre `surface`), columna centrada (`maxWidth: 740`), fuente e interlineado configurables.
