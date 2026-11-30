import 'package:flutter/widgets.dart';

import 'app_localizations.dart';
import 'app_localizations_es.dart';

export 'app_localizations.dart';

/// Acceso seguro a las traducciones activas con respaldo en español para tests aislados.
extension SelaLocalizationsContext on BuildContext {
  AppLocalizations get l10n =>
      AppLocalizations.of(this) ?? AppLocalizationsEs();
}
