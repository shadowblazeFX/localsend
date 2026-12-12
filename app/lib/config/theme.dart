import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:localsend_app/model/persistence/color_mode.dart';
import 'package:localsend_app/provider/device_info_provider.dart';
import 'package:localsend_app/util/native/platform_check.dart';
import 'package:localsend_app/util/ui/dynamic_colors.dart';
import 'package:refena_flutter/refena_flutter.dart';

const beamBlue = Color(0xFF2563EB);
const beamLightBg = Color(0xFFF6F8FB);
const beamLightBorder = Color(0xFFE5EAF1);
const beamDarkBg = Color(0xFF0F172A);
const beamDarkCard = Color(0xFF1E293B);

final _borderRadius = BorderRadius.circular(10);

ThemeData getTheme(ColorMode colorMode, Color customColor, Brightness brightness, DynamicColors? dynamicColors) {
  final colorScheme = _determineColorScheme(colorMode, customColor, brightness, dynamicColors);
  final isLight = colorScheme.brightness == Brightness.light;
  final borderColor = isLight ? beamLightBorder : colorScheme.outlineVariant;

  final inputBorder = OutlineInputBorder(
    borderSide: BorderSide(color: borderColor),
    borderRadius: _borderRadius,
  );

  final String? fontFamily;
  if (checkPlatform([TargetPlatform.windows])) {
    fontFamily = 'Segoe UI Variable Display';
  } else if (checkPlatform([TargetPlatform.linux])) {
    fontFamily = 'Noto Sans';
  } else {
    fontFamily = null;
  }

  return ThemeData(
    colorScheme: colorScheme,
    useMaterial3: true,
    scaffoldBackgroundColor: isLight ? beamLightBg : (colorMode == ColorMode.oled ? Colors.black : beamDarkBg),
    cardColor: isLight ? Colors.white : (colorMode == ColorMode.oled ? const Color(0xFF111111) : beamDarkCard),
    cardTheme: CardThemeData(
      elevation: 0,
      color: isLight ? Colors.white : (colorMode == ColorMode.oled ? const Color(0xFF111111) : beamDarkCard),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: borderColor, width: 1),
      ),
    ),
    visualDensity: VisualDensity.standard,
    navigationBarTheme: NavigationBarThemeData(
      height: 64,
      elevation: 0,
      backgroundColor: isLight ? Colors.white : (colorMode == ColorMode.oled ? Colors.black : beamDarkCard),
      surfaceTintColor: Colors.transparent,
      indicatorColor: isLight ? const Color(0xFFDBEAFE) : colorScheme.primaryContainer,
      iconTheme: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return IconThemeData(color: colorScheme.primary, size: 22);
        }
        return IconThemeData(color: isLight ? const Color(0xFF64748B) : Colors.white70, size: 22);
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.selected)) {
          return TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: colorScheme.primary);
        }
        return TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: isLight ? const Color(0xFF64748B) : Colors.white70);
      }),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: isLight ? const Color(0xFFF1F5F9) : colorScheme.secondaryContainer,
      border: inputBorder,
      focusedBorder: OutlineInputBorder(
        borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
        borderRadius: _borderRadius,
      ),
      enabledBorder: inputBorder,
      contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 12),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        elevation: 0,
        foregroundColor: isLight ? null : Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      ),
    ),
    fontFamily: fontFamily,
  );
}

Future<void> updateSystemOverlayStyle(BuildContext context) async {
  final brightness = Theme.of(context).brightness;
  await updateSystemOverlayStyleWithBrightness(brightness);
}

Future<void> updateSystemOverlayStyleWithBrightness(Brightness brightness) async {
  if (checkPlatform([TargetPlatform.android])) {
    final darkMode = brightness == Brightness.dark;
    final androidSdkInt = RefenaScope.defaultRef.read(deviceInfoProvider).androidSdkInt ?? 0;
    final bool edgeToEdge = androidSdkInt >= 29;

    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge); // ignore: unawaited_futures

    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: brightness == Brightness.light ? Brightness.dark : Brightness.light,
        systemNavigationBarColor: edgeToEdge ? Colors.transparent : (darkMode ? Colors.black : Colors.white),
        systemNavigationBarContrastEnforced: false,
        systemNavigationBarIconBrightness: darkMode ? Brightness.light : Brightness.dark,
      ),
    );
  } else {
    SystemChrome.setSystemUIOverlayStyle(
      SystemUiOverlayStyle(
        statusBarBrightness: brightness,
        statusBarColor: Colors.transparent,
      ),
    );
  }
}

extension ThemeDataExt on ThemeData {
  Color get cardColorWithElevation {
    return cardColor;
  }
}

extension ColorSchemeExt on ColorScheme {
  Color get warning {
    return Colors.orange;
  }

  Color? get secondaryContainerIfDark {
    return brightness == Brightness.dark ? secondaryContainer : null;
  }

  Color? get onSecondaryContainerIfDark {
    return brightness == Brightness.dark ? onSecondaryContainer : null;
  }
}

extension InputDecorationThemeExt on InputDecorationThemeData {
  BorderRadius get borderRadius => _borderRadius;
}

ColorScheme _determineColorScheme(ColorMode mode, Color customColor, Brightness brightness, DynamicColors? dynamicColors) {
  final defaultColorScheme = ColorScheme.fromSeed(
    seedColor: beamBlue,
    brightness: brightness,
  ).copyWith(
    primary: brightness == Brightness.light ? beamBlue : const Color(0xFF60A5FA),
    surface: brightness == Brightness.light ? Colors.white : beamDarkCard,
  );

  final colorScheme = switch (mode) {
    ColorMode.system => brightness == Brightness.light ? dynamicColors?.light : dynamicColors?.dark,
    ColorMode.localsend => null,
    ColorMode.oled => (dynamicColors?.dark ?? defaultColorScheme).copyWith(
      surface: Colors.black,
    ),
    ColorMode.custom => ColorScheme.fromSeed(
      seedColor: customColor,
      brightness: brightness,
    ),
  };

  return colorScheme ?? defaultColorScheme;
}

