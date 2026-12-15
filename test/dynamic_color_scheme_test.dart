// ignore_for_file: deprecated_member_use

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:m3e_core/m3e_core.dart' as m3e;
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:updatium/providers/settings_provider.dart';
import 'package:updatium/utils/dynamic_color_m3e_bridge.dart';
import 'package:updatium/utils/dynamic_color_scheme.dart';

void main() {
  test('preserves dynamic color roles when converting to material_ui', () {
    final source = (
      brightness: Brightness.light,
      primary: const Color(0xff6750a4),
      onPrimary: const Color(0xffffffff),
      primaryContainer: const Color(0xffeaddff),
      onPrimaryContainer: const Color(0xff21005d),
      secondary: const Color(0xff625b71),
      onSecondary: const Color(0xffffffff),
      secondaryContainer: const Color(0xffe8def8),
      onSecondaryContainer: const Color(0xff1d192b),
      tertiary: const Color(0xff7d5260),
      onTertiary: const Color(0xffffffff),
      tertiaryContainer: const Color(0xffffd8e4),
      onTertiaryContainer: const Color(0xff31111d),
      error: const Color(0xffb3261e),
      onError: const Color(0xffffffff),
      errorContainer: const Color(0xfff9dedc),
      onErrorContainer: const Color(0xff410e0b),
      surface: const Color(0xfffef7ff),
      onSurface: const Color(0xff1d1b20),
      surfaceVariant: const Color(0xffe7e0ec),
      onSurfaceVariant: const Color(0xff49454f),
      outline: const Color(0xff79747e),
      outlineVariant: const Color(0xffcac4d0),
      inverseSurface: const Color(0xff322f35),
      onInverseSurface: const Color(0xfff5eff7),
      inversePrimary: const Color(0xffd0bcff),
      shadow: const Color(0xff000000),
      surfaceTint: const Color(0xff6750a4),
      scrim: const Color(0xff000000),
    );

    final converted = materialUiColorSchemeFromDynamic(source);

    expect(converted.primary, source.primary);
    expect(converted.onPrimary, source.onPrimary);
    expect(converted.secondaryContainer, source.secondaryContainer);
    expect(converted.errorContainer, source.errorContainer);
    expect(converted.surface, source.surface);
    expect(converted.surfaceVariant, source.surfaceVariant);
    expect(converted.inversePrimary, source.inversePrimary);
  });

  testWidgets('M3E buttons use the active material_ui color roles', (
    tester,
  ) async {
    final scheme = ColorScheme.fromSeed(seedColor: const Color(0xff1267a5));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(colorScheme: scheme),
        home: Builder(
          builder: (context) => Column(
            children: [
              m3e.M3EButton(
                style: m3e.M3EButtonStyle.filled,
                onPressed: () {},
                child: const Text('filled'),
              ).withMaterialUiTheme(context),
              m3e.M3EButton(
                style: m3e.M3EButtonStyle.tonal,
                onPressed: () {},
                child: const Text('tonal'),
              ).withMaterialUiTheme(context),
              m3e.M3EButton(
                style: m3e.M3EButtonStyle.outlined,
                onPressed: () {},
                child: const Text('outlined'),
              ).withMaterialUiTheme(context),
              m3e.M3EButton(
                style: m3e.M3EButtonStyle.filled,
                size: m3e.M3EButtonSize.md,
                semanticLabel: 'custom semantic',
                onPressed: () {},
                decoration: m3e.M3EButtonDecoration.styleFrom(
                  backgroundColor: scheme.error,
                  foregroundColor: scheme.onError,
                ),
                child: const Text('custom'),
              ).withMaterialUiTheme(context),
            ],
          ),
        ),
      ),
    );

    final buttons = tester
        .widgetList<m3e.M3EButton>(find.byType(m3e.M3EButton))
        .toList();
    expect(buttons, hasLength(4));
    expect(buttons[0].decoration!.backgroundColor!.resolve({}), scheme.primary);
    expect(
      buttons[0].decoration!.foregroundColor!.resolve({}),
      scheme.onPrimary,
    );
    expect(
      buttons[1].decoration!.backgroundColor!.resolve({}),
      scheme.secondaryContainer,
    );
    expect(buttons[2].decoration!.side!.resolve({})!.color, scheme.outline);
    expect(
      buttons[0].decoration!.foregroundColor!.resolve({WidgetState.disabled}),
      scheme.onSurface.withValues(alpha: 0.38),
    );
    expect(
      buttons[2].decoration!.side!.resolve({WidgetState.disabled})!.color,
      scheme.onSurface.withValues(alpha: 0.12),
    );
    expect(
      buttons[0].decoration!.textStyle,
      Theme.of(tester.element(find.text('filled'))).textTheme.labelLarge,
    );
    expect(buttons[3].decoration!.backgroundColor!.resolve({}), scheme.error);
    expect(buttons[3].decoration!.foregroundColor!.resolve({}), scheme.onError);
    expect(buttons[3].size, m3e.M3EButtonSize.md);
    expect(buttons[3].semanticLabel, 'custom semantic');
  });

  testWidgets('M3E buttons respect disabled tactile feedback', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final settingsProvider = SettingsProvider();
    settingsProvider.prefs = await SharedPreferences.getInstance();
    settingsProvider.tactileFeedbackEnabled = false;

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: settingsProvider,
        child: MaterialApp(
          home: Builder(
            builder: (context) => m3e.M3EButton(
              onPressed: () {},
              child: const Text('button'),
            ).withMaterialUiTheme(context),
          ),
        ),
      ),
    );

    final button = tester.widget<m3e.M3EButton>(find.byType(m3e.M3EButton));
    expect(button.enableFeedback, isFalse);
    expect(button.decoration!.enableFeedback, isFalse);
    expect(button.decoration!.haptic, m3e.M3EHapticFeedback.none);
  });
}
