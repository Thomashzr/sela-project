import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../features/bible_reader/widgets/bible_reader_screen.dart';
import 'theme/app_theme.dart';
import 'theme/theme_provider.dart';

/// Raíz visual de la aplicación de escritorio Sela.
class SelaApp extends ConsumerWidget {
  const SelaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final themeMode = ref.watch(themeModeProvider);

    return MaterialApp(
      title: 'Sela',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: themeMode,
      home: const BibleReaderScreen(),
    );
  }
}
