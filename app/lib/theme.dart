import 'package:flutter/material.dart';

// Палитра в духе Discord: тёмные панели, blurple-акцент, спокойный текст.
const kBackground = Color(0xFF313338);
const kSidebar = Color(0xFF2B2D31);
const kRail = Color(0xFF1E1F22);
const kAccent = Color(0xFF5865F2);
const kTextPrimary = Color(0xFFF2F3F5);
const kTextMuted = Color(0xFFB5BAC1);
const kDanger = Color(0xFFED4245);
const kOnline = Color(0xFF23A55A);

const kInput = Color(0xFF383A40);
const kHover = Color(0xFF35373C);
const kSelected = Color(0xFF404249);
const kDivider = Color(0xFF3F4147);
const kGreen = Color(0xFF248046);
const kLink = Color(0xFF00A8FC);

ThemeData buildTheme() {
  final base = ThemeData(
    brightness: Brightness.dark,
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: kAccent,
      brightness: Brightness.dark,
    ).copyWith(
      primary: kAccent,
      onPrimary: Colors.white,
      secondary: kAccent,
      onSecondary: Colors.white,
      surface: kSidebar,
      onSurface: kTextPrimary,
      error: kDanger,
      onError: Colors.white,
      outline: kDivider,
    ),
  );

  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(4),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(8),
    borderSide: BorderSide.none,
  );

  return base.copyWith(
    scaffoldBackgroundColor: kBackground,
    dividerColor: kDivider,
    canvasColor: kRail,
    textTheme: base.textTheme
        .apply(bodyColor: kTextPrimary, displayColor: kTextPrimary)
        .copyWith(
          bodyMedium: const TextStyle(fontSize: 15, height: 1.375),
          bodySmall: const TextStyle(fontSize: 12, height: 1.35),
          titleMedium: const TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w600,
          ),
        ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: kInput,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      hintStyle: const TextStyle(color: kTextMuted, fontSize: 14),
      labelStyle: const TextStyle(color: kTextMuted),
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: const BorderSide(color: kAccent, width: 1),
      ),
      errorBorder: inputBorder.copyWith(
        borderSide: const BorderSide(color: kDanger, width: 1),
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: kAccent,
        foregroundColor: Colors.white,
        elevation: 0,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        shape: buttonShape,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: kAccent,
        foregroundColor: Colors.white,
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        shape: buttonShape,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: kTextPrimary,
        side: const BorderSide(color: kDivider),
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        shape: buttonShape,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: kTextPrimary,
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 10),
        shape: buttonShape,
        textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        foregroundColor: kTextMuted,
        highlightColor: kHover,
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: const Color(0xFF111214),
      contentTextStyle: const TextStyle(color: kTextPrimary, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: const Color(0xFF111214),
        borderRadius: BorderRadius.circular(4),
      ),
      textStyle: const TextStyle(color: kTextPrimary, fontSize: 12),
      waitDuration: const Duration(milliseconds: 350),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: const Color(0xFF111214),
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      textStyle: const TextStyle(color: kTextPrimary, fontSize: 14),
    ),
    dividerTheme: const DividerThemeData(color: kDivider, thickness: 1),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: kAccent),
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: kAccent,
      selectionColor: Color(0x665865F2),
      selectionHandleColor: kAccent,
    ),
    scrollbarTheme: ScrollbarThemeData(
      thumbColor: WidgetStateProperty.all(const Color(0xFF1A1B1E)),
      radius: const Radius.circular(4),
      thickness: WidgetStateProperty.all(6),
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? Colors.white
            : const Color(0xFFB5BAC1),
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? kGreen : kInput,
      ),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? kAccent
            : Colors.transparent,
      ),
      side: const BorderSide(color: kTextMuted),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(3)),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: kSidebar,
      side: BorderSide.none,
      labelStyle: const TextStyle(color: kTextPrimary, fontSize: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
    ),
  );
}
