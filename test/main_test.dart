import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:updatium/main.dart';
import 'package:updatium/providers/settings_provider.dart';

void main() {
  group('Main App Tests', () {
    test('supportedLocales contains English', () {
      expect(supportedLocales.any((l) => l.key.languageCode == 'en'), isTrue);
    });

    test('supportedLocales contains multiple languages', () {
      expect(supportedLocales.length, greaterThan(20));
    });

    test(
      'system Hebrew locale resolves to the supported Hebrew translation',
      () {
        expect(
          resolveSupportedLocale(
            supportedLocales.map((locale) => locale.key).toList(),
            const [Locale('he', 'IL')],
          ),
          const Locale('he'),
        );
      },
    );

    test('regional forced locale survives settings reload', () async {
      SharedPreferences.setMockInitialValues({});
      final writer = SettingsProvider()
        ..prefs = await SharedPreferences.getInstance();
      writer.forcedLocale = tryParseLocale('pt-BR');

      final reader = SettingsProvider()
        ..prefs = await SharedPreferences.getInstance();
      expect(reader.forcedLocale, const Locale('pt', 'BR'));
    });

    testWidgets('Hebrew uses RTL direction and Material UI translations', (
      tester,
    ) async {
      late TextDirection textDirection;
      late String cancelLabel;

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('he'),
          supportedLocales: const [Locale('he')],
          localizationsDelegates: materialUiLocalizationDelegates(const []),
          home: Builder(
            builder: (context) {
              textDirection = Directionality.of(context);
              cancelLabel = MaterialLocalizations.of(context).cancelButtonLabel;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(textDirection, TextDirection.rtl);
      expect(cancelLabel, 'ביטול');
    });

    test('fdroid flag is false by default', () {
      expect(fdroid, isFalse);
    });

    test('globalNavigatorKey is defined', () {
      expect(globalNavigatorKey, isNotNull);
    });
  });

  group('App Constants Tests', () {
    test('updatiumId is defined', () {
      expect(updatiumId, isNotEmpty);
      expect(updatiumId, equals('io.github.omeritzics.updatium'));
    });

    test('updatiumUrl is defined', () {
      expect(updatiumUrl, startsWith('https://'));
    });

    test('updatiumThemeColor is defined', () {
      expect(updatiumThemeColor, isNotNull);
    });
  });
}
