import 'package:localsend_app/gen/strings.g.dart';

Future<void> initI18n() async {
  // English-only build; no extra plural resolvers needed.
}

extension AppLocaleExt on AppLocale {
  /// The name of the locale in its own language.
  String getLocaleName() {
    return switch (this) {
      AppLocale.en => 'English',
    };
  }
}
