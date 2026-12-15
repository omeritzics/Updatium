// ignore_for_file: deprecated_member_use

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';
import 'package:updatium/pages/home.dart';
import 'package:updatium/providers/apps_provider.dart';
import 'package:updatium/providers/logs_provider.dart';
import 'package:updatium/providers/native_provider.dart';
import 'package:updatium/providers/notifications_provider.dart';
import 'package:updatium/providers/settings_provider.dart';
import 'package:updatium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:dynamic_color/dynamic_color.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:background_fetch/background_fetch.dart';
import 'package:updatium/services/bg_updates.dart';
import 'package:updatium/utils/dynamic_color_scheme.dart';

import 'package:updatium/services/slang_converter.dart';
import 'package:quick_localization/src/quick_localization_controller.dart';
import 'package:quick_localization/src/localization.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:updatium/services/github_star_prompt.dart';

List<MapEntry<Locale, String>> supportedLocales = const [
  MapEntry(Locale('en'), 'English'),
  MapEntry(Locale('el'), 'Ελληνικά'),
  MapEntry(Locale('zh'), '简体中文'),
  // MapEntry(Locale.fromSubtags(languageCode: 'zh', countryCode: 'TW'), '臺灣話'),
  MapEntry(Locale('it'), 'Italiano'),
  MapEntry(Locale('ja'), '日本語'),
  MapEntry(Locale('he'), 'עברית'),
  MapEntry(Locale('hi'), 'हिन्दी'),
  MapEntry(Locale('hu'), 'Magyar'),
  MapEntry(Locale('de'), 'Deutsch'),
  MapEntry(Locale('fa'), 'فارسی'),
  MapEntry(Locale('fr'), 'Français'),
  MapEntry(Locale('es'), 'Español'),
  MapEntry(Locale('pl'), 'Polski'),
  MapEntry(Locale('ru'), 'Русский'),
  MapEntry(Locale('bs'), 'Bosanski'),
  MapEntry(Locale('pt'), 'Português'),
  MapEntry(Locale('pt', 'BR'), 'Brasileiro'),
  MapEntry(Locale('cs'), 'Česky'),
  MapEntry(Locale('sv'), 'Svenska'),
  MapEntry(Locale('nl'), 'Nederlands'),
  MapEntry(Locale('vi'), 'Tiếng Việt'),
  MapEntry(Locale('tr'), 'Türkçe'),
  MapEntry(Locale('uk'), 'Українська'),
  MapEntry(Locale('da'), 'Dansk'),
  MapEntry(Locale('et'), 'Eesti'),
  MapEntry(Locale('en', 'EO'), 'Esperanto'), // https://github.com/aissat/easy_localization/issues/220#issuecomment-846035493
  MapEntry(Locale('id'), 'Bahasa Indonesia'),
  MapEntry(Locale('ko'), '한국어'),
  MapEntry(Locale('ca'), 'Català'),
  MapEntry(Locale('ar'), 'العربية'),
  MapEntry(Locale('ml'), 'മലയാളം'),
  MapEntry(Locale('gl'), 'Galego'),
  MapEntry(Locale('bg'), 'Български'),
  // MapEntry(Locale('en', 'KU'), 'Kurdî'),
  MapEntry(Locale('ms'), 'Bahasa Melayu'),
  MapEntry(Locale('nb'), 'Norsk (Bokmål)'),
  MapEntry(Locale('bn'), 'বাংলা'),
  MapEntry(Locale('ro'), 'Română'),
  MapEntry(Locale('ug'), 'ئۇيغۇرچە'),
  MapEntry(Locale('hy'), 'Հայերեն'),
  MapEntry(Locale('ta'), 'தமிழ்'),
  MapEntry(Locale('fil'), 'Filipino'),
];
var fdroid = false;

final globalNavigatorKey = GlobalKey<NavigatorState>();

Locale resolveSupportedLocale(
  List<Locale> supportedLocales,
  Iterable<Locale> preferredLocales, {
  Locale fallbackLocale = const Locale('en'),
}) {
  final preferred = preferredLocales.toList();
  if (preferred.isEmpty) preferred.add(fallbackLocale);
  return basicLocaleListResolution(preferred, supportedLocales);
}

List<LocalizationsDelegate<dynamic>> materialUiLocalizationDelegates(
  Iterable<LocalizationsDelegate<dynamic>> delegates,
) => [...delegates, ...GlobalMaterialLocalizations.delegates];

Future<void> loadTranslations() async {
  // See easy_localization/issues/210
  await QuickLocalizationController.initQuickLocation();
  try {
    await SettingsProvider().initializeSettings();
    var forceLocale = SettingsProvider().forcedLocale;
    final controller = QuickLocalizationController(
      saveLocale: true,
      forceLocale: forceLocale,
      fallbackLocale: Locale('en'),
      supportedLocales: supportedLocales.map((e) => e.key).toList(),
      assetLoader: RootBundleAssetLoader.fromRootBundle(),
      useOnlyLangCode: false,
      useFallbackTranslations: true,
      path: 'assets/translations',
      onLoadError: (FlutterError e) {
        throw e;
      },
    );
    await controller.loadTranslations();
    Localization.load(
      controller.locale,
      translations: controller.translations,
      fallbackTranslations: controller.fallbackTranslations,
    );
  } finally {
    // Clean up the temporary SettingsProvider instance
    SettingsProvider().dispose();
  }
}

@pragma('vm:entry-point')
void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    // Load Let's Encrypt certificate for network compatibility
    ByteData data = await PlatformAssetBundle().load(
      'assets/ca/lets-encrypt-r3.pem',
    );
    SecurityContext.defaultContext.setTrustedCertificatesBytes(
      data.buffer.asUint8List(),
    );
  } catch (e) {
    // Already added, do nothing (see #375)
  }
  await initializeDateFormatting();
  final settingsProvider = SettingsProvider();
  await settingsProvider.initializeSettings();
  if (settingsProvider.useSystemFont) await NativeFeatures.loadSystemFont();
  await QuickLocalization.ensureInitialized();
  // Safely check Android version
  try {
    final androidInfo = await DeviceInfoPlugin().androidInfo.timeout(
      const Duration(seconds: 3),
    );
    if (androidInfo.version.sdkInt >= 29) {
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          systemNavigationBarColor: Colors.transparent,
          statusBarColor: Colors.transparent,
          systemStatusBarContrastEnforced: false,
        ),
      );
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  } catch (e) {
    debugPrint('Failed to get Android info or timed out: $e');
  }

  final np = NotificationsProvider();
  try {
    await np.initialize().timeout(const Duration(seconds: 5));
  } catch (e) {
    debugPrint('Failed to initialize notifications or timed out: $e');
  }
  FlutterForegroundTask.initCommunicationPort();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (context) => AppsProvider()),
        ChangeNotifierProvider<SettingsProvider>.value(value: settingsProvider),
        Provider(create: (context) => np),
        ChangeNotifierProvider(create: (context) => LogsProvider()),
      ],
      child: QuickLocalization(
        supportedLocales: supportedLocales.map((e) => e.key).toList(),
        path: 'assets/translations',
        fallbackLocale: Locale('en'),
        useOnlyLangCode: false,
        saveLocale: false,
        startLocale: settingsProvider.forcedLocale,
        child: const Updatium(),
      ),
    ),
  );
  BackgroundFetch.registerHeadlessTask(backgroundFetchHeadlessTask);
}

class Updatium extends StatefulWidget {
  const Updatium({super.key});

  @override
  State<Updatium> createState() => _UpdatiumState();
}

class _UpdatiumState extends State<Updatium> with WidgetsBindingObserver {
  var existingUpdateInterval = -1;
  SettingsProvider? _settingsProvider;
  int? _lastAppliedInterval;
  bool? _lastAppliedUseFGService;

  @override
  void initState() {
    super.initState();
    initPlatformState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      requestNonOptionalPermissions();
    });

    // Store provider reference to avoid using context in callback
    _settingsProvider = context.read<SettingsProvider>();

    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    if (_settingsProvider?.forcedLocale != null) return;

    final resolvedLocale = resolveSupportedLocale(
      context.supportedLocales,
      locales ?? WidgetsBinding.instance.platformDispatcher.locales,
      fallbackLocale: context.fallbackLocale ?? const Locale('en'),
    );
    if (context.locale != resolvedLocale) {
      context.setLocale(resolvedLocale);
    }
  }

  Future<void> requestNonOptionalPermissions() async {
    // Handle notification and battery optimization permissions
    final NotificationPermission notificationPermission =
        await FlutterForegroundTask.checkNotificationPermission();
    if (notificationPermission != NotificationPermission.granted) {
      await FlutterForegroundTask.requestNotificationPermission();
    }
    if (!await FlutterForegroundTask.isIgnoringBatteryOptimizations) {
      // ignore: use_build_context_synchronously
      var settingsProvider = context.read<SettingsProvider>();
      if (settingsProvider.showBatteryOptimizationPrompt) {
        await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> initPlatformState() async {
    // Configure background fetch tasks
    await BackgroundFetch.configure(
      BackgroundFetchConfig(
        minimumFetchInterval: 15,
        stopOnTerminate: false,
        startOnBoot: true,
        enableHeadless: true,
        requiresBatteryNotLow: false,
        requiresCharging: false,
        requiresStorageNotLow: false,
        requiresDeviceIdle: false,
        requiredNetworkType: NetworkType.ANY,
      ),
      (String taskId) async {
        await bgUpdateCheck(taskId, null);
        BackgroundFetch.finish(taskId);
      },
      (String taskId) async {
        context.read<LogsProvider>().add('BG update task timed out.');
        BackgroundFetch.finish(taskId);
      },
    );
    if (!mounted) return;
  }

  @override
  Widget build(BuildContext context) {
    SettingsProvider settingsProvider = context.watch<SettingsProvider>();
    AppsProvider appsProvider = context.read<AppsProvider>();
    LogsProvider logs = context.read<LogsProvider>();
    NotificationsProvider notifs = context.read<NotificationsProvider>();

    // Toggle between Foreground Service and Background Fetch
    // Only re-apply when the relevant settings actually change, not on
    // every rebuild - otherwise BackgroundFetch keeps getting stopped
    // and restarted, which can prevent it from ever firing.
    if (_lastAppliedInterval != settingsProvider.updateInterval ||
        _lastAppliedUseFGService != settingsProvider.useFGService) {
      _lastAppliedInterval = settingsProvider.updateInterval;
      _lastAppliedUseFGService = settingsProvider.useFGService;

      applyBackgroundUpdateSettings(
        updateInterval: settingsProvider.updateInterval,
        useFGService: settingsProvider.useFGService,
      );
    }

    if (settingsProvider.prefs == null) {
      settingsProvider.initializeSettings();
    } else {
      bool isFirstRun = settingsProvider.checkAndFlipFirstRun();
      if (isFirstRun) {
        logs.add('This is the first ever run of Updatium.');
        // Auto-add Updatium to tracked apps list on first run
        if (!fdroid) {
          getInstalledInfo(updatiumId)
              .then((value) {
                if (value?.versionName != null) {
                  appsProvider.saveApps([
                    App(
                      updatiumId,
                      updatiumUrl,
                      'omeritzics',
                      'Updatium',
                      value!.versionName,
                      value.versionName!,
                      [],
                      0,
                      {
                        'versionDetection': true,
                        'apkFilterRegEx': 'fdroid',
                        'invertAPKFilter': true,
                        'includePrereleases': false,
                      },
                      null,
                      false,
                    ),
                  ], onlyIfExists: false);
                }
              })
              .catchError((err) {
                debugPrint(err);
              });
        }
      }

      // Sync local and device locale if needed
      if (!supportedLocales.map((e) => e.key).contains(context.locale)) {
        settingsProvider.resetLocaleSafe(context);
      } else if (settingsProvider.forcedLocale != null &&
          context.locale != settingsProvider.forcedLocale) {
        // Apply forced locale if it's set but not currently active
        context.setLocale(settingsProvider.forcedLocale!);
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      notifs.checkLaunchByNotif();
      GitHubStarPrompt.initializeAndCheck(context);
    });

    return DynamicColorBuilder(
      builder: (lightDynamic, darkDynamic) {
        ColorScheme lightColorScheme;
        ColorScheme darkColorScheme;

        // Configure ColorScheme (Material You vs Seed)
        if (lightDynamic != null &&
            darkDynamic != null &&
            settingsProvider.useMaterialYou) {
          lightColorScheme = materialUiColorSchemeFromDynamic((
            brightness: lightDynamic.brightness,
            primary: lightDynamic.primary,
            onPrimary: lightDynamic.onPrimary,
            primaryContainer: lightDynamic.primaryContainer,
            onPrimaryContainer: lightDynamic.onPrimaryContainer,
            secondary: lightDynamic.secondary,
            onSecondary: lightDynamic.onSecondary,
            secondaryContainer: lightDynamic.secondaryContainer,
            onSecondaryContainer: lightDynamic.onSecondaryContainer,
            tertiary: lightDynamic.tertiary,
            onTertiary: lightDynamic.onTertiary,
            tertiaryContainer: lightDynamic.tertiaryContainer,
            onTertiaryContainer: lightDynamic.onTertiaryContainer,
            error: lightDynamic.error,
            onError: lightDynamic.onError,
            errorContainer: lightDynamic.errorContainer,
            onErrorContainer: lightDynamic.onErrorContainer,
            surface: lightDynamic.surface,
            onSurface: lightDynamic.onSurface,
            surfaceVariant: lightDynamic.surfaceVariant,
            onSurfaceVariant: lightDynamic.onSurfaceVariant,
            outline: lightDynamic.outline,
            outlineVariant: lightDynamic.outlineVariant,
            inverseSurface: lightDynamic.inverseSurface,
            onInverseSurface: lightDynamic.onInverseSurface,
            inversePrimary: lightDynamic.inversePrimary,
            shadow: lightDynamic.shadow,
            surfaceTint: lightDynamic.surfaceTint,
            scrim: lightDynamic.scrim,
          ));
          darkColorScheme = materialUiColorSchemeFromDynamic((
            brightness: darkDynamic.brightness,
            primary: darkDynamic.primary,
            onPrimary: darkDynamic.onPrimary,
            primaryContainer: darkDynamic.primaryContainer,
            onPrimaryContainer: darkDynamic.onPrimaryContainer,
            secondary: darkDynamic.secondary,
            onSecondary: darkDynamic.onSecondary,
            secondaryContainer: darkDynamic.secondaryContainer,
            onSecondaryContainer: darkDynamic.onSecondaryContainer,
            tertiary: darkDynamic.tertiary,
            onTertiary: darkDynamic.onTertiary,
            tertiaryContainer: darkDynamic.tertiaryContainer,
            onTertiaryContainer: darkDynamic.onTertiaryContainer,
            error: darkDynamic.error,
            onError: darkDynamic.onError,
            errorContainer: darkDynamic.errorContainer,
            onErrorContainer: darkDynamic.onErrorContainer,
            surface: darkDynamic.surface,
            onSurface: darkDynamic.onSurface,
            surfaceVariant: darkDynamic.surfaceVariant,
            onSurfaceVariant: darkDynamic.onSurfaceVariant,
            outline: darkDynamic.outline,
            outlineVariant: darkDynamic.outlineVariant,
            inverseSurface: darkDynamic.inverseSurface,
            onInverseSurface: darkDynamic.onInverseSurface,
            inversePrimary: darkDynamic.inversePrimary,
            shadow: darkDynamic.shadow,
            surfaceTint: darkDynamic.surfaceTint,
            scrim: darkDynamic.scrim,
          ));
        } else {
          lightColorScheme = ColorScheme.fromSeed(
            seedColor: settingsProvider.themeColor,
          );
          darkColorScheme = ColorScheme.fromSeed(
            seedColor: settingsProvider.themeColor,
            brightness: Brightness.dark,
          );
        }

        // Apply pure black surface for AMOLED black theme
        // Apply semi-transparent surface colors for AMOLED black theme
        if (settingsProvider.useBlackTheme) {
          darkColorScheme = darkColorScheme.copyWith(
            surface: Colors.black,
            // surfaceContainerHighest: Colors.white.withValues(alpha: 0.17),
            // surfaceContainerHigh: Colors.white.withValues(alpha: 0.12),
            // surfaceContainer: Colors.white.withValues(alpha: 0.08),
            // surfaceContainerLow: Colors.white.withValues(alpha: 0.04),
            // surfaceContainerLowest: Colors.white.withValues(alpha: 0.02),
            surfaceDim: Colors.black,
            surfaceBright: Colors.white.withValues(alpha: 0.05),
            onSurface: Colors.white,
            onSurfaceVariant: Colors.white.withValues(alpha: 0.7),
            outline: Colors.white,
            outlineVariant: Colors.white.withValues(alpha: 0.85),
          );
        }

        // Determine primary font based on locale
        String getPrimaryFontForLocale(Locale locale) {
          if (settingsProvider.useSystemFont) {
            return 'SystemFont';
          }

          // CJK languages
          if (locale.languageCode == 'zh' ||
              locale.languageCode == 'ja' ||
              locale.languageCode == 'ko') {
            return 'NotoSansCJK';
          }

          // Arabic
          if (locale.languageCode == 'ar' ||
              locale.languageCode == 'fa' ||
              locale.languageCode == 'ug') {
            return 'NotoSansArabic';
          }

          // Default to Google Sans for other languages
          return 'GoogleSans';
        }

        // Determine fallback fonts
        List<String> getFallbackFonts() {
          if (settingsProvider.useSystemFont) {
            // Let the platform provide script-specific fallback fonts.
            return const [];
          }

          final primary = getPrimaryFontForLocale(context.locale);
          const allFonts = ['GoogleSans', 'NotoSansCJK', 'NotoSansArabic'];
          return allFonts.where((f) => f != primary).toList();
        }

        // Shared theme component generator with Material Design Expressive
        ThemeData createTheme(ColorScheme scheme, bool isDark) {
          return ThemeData(
            useMaterial3: true,
            colorScheme: scheme,
            focusColor: scheme.primary.withValues(alpha: 0.18),
            fontFamily: getPrimaryFontForLocale(context.locale),
            fontFamilyFallback: getFallbackFonts(),

            // Material 3 Outlined Text Fields
            inputDecorationTheme: InputDecorationTheme(
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(4),
              ),
              enabledBorder: OutlineInputBorder(
                borderSide: BorderSide(color: scheme.outline),
              ),
              focusedBorder: OutlineInputBorder(
                borderSide: BorderSide(color: scheme.primary, width: 2),
              ),
              errorBorder: OutlineInputBorder(
                borderSide: BorderSide(color: scheme.error, width: 2),
              ),
              focusedErrorBorder: OutlineInputBorder(
                borderSide: BorderSide(color: scheme.error, width: 2),
              ),
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 16,
                vertical: 16,
              ),
            ),

            // Modern progress indicator
            progressIndicatorTheme: ProgressIndicatorThemeData(year2023: false),

            // Modern slider design
            sliderTheme: SliderThemeData(year2023: false),

            listTileTheme: ListTileThemeData(
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 6,
                vertical: 6,
              ),
            ),

            // Material 3 Menu Theme
            dropdownMenuTheme: DropdownMenuThemeData(
              inputDecorationTheme: InputDecorationTheme(
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
                enabledBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: scheme.outline),
                ),
                focusedBorder: OutlineInputBorder(
                  borderSide: BorderSide(color: scheme.primary, width: 2),
                ),
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 16,
                ),
              ),
            ),

            // Expressive Page Transitions
            pageTransitionsTheme: const PageTransitionsTheme(
              builders: {
                TargetPlatform.android: PredictiveBackPageTransitionsBuilder(),
              },
            ),

            // Expressive Text Selection
            textSelectionTheme: TextSelectionThemeData(
              selectionColor: scheme.primary.withValues(alpha: 0.3),
              selectionHandleColor: scheme.primary,
              cursorColor: scheme.primary,
            ),
          );
        }

        return MaterialApp(
          title: 'Updatium',
          localizationsDelegates: materialUiLocalizationDelegates(
            context.localizationDelegates,
          ),
          supportedLocales: context.supportedLocales,
          locale: context.locale,
          navigatorKey: globalNavigatorKey,
          debugShowCheckedModeBanner: false,
          theme: createTheme(
            settingsProvider.theme == ThemeSettings.dark
                ? darkColorScheme
                : lightColorScheme,
            settingsProvider.theme == ThemeSettings.dark,
          ),
          darkTheme: createTheme(
            settingsProvider.theme == ThemeSettings.light
                ? lightColorScheme
                : darkColorScheme,
            settingsProvider.theme != ThemeSettings.light,
          ),
          builder: (context, child) {
            return Shortcuts(
              shortcuts: <LogicalKeySet, Intent>{
                LogicalKeySet(LogicalKeyboardKey.select):
                    const ActivateIntent(),
                LogicalKeySet(LogicalKeyboardKey.enter): const ActivateIntent(),
                LogicalKeySet(LogicalKeyboardKey.space): const ActivateIntent(),
                LogicalKeySet(LogicalKeyboardKey.numpadEnter):
                    const ActivateIntent(),
                LogicalKeySet(LogicalKeyboardKey.gameButtonA):
                    const ActivateIntent(),
                LogicalKeySet(LogicalKeyboardKey.gameButtonSelect):
                    const ActivateIntent(),
                LogicalKeySet(LogicalKeyboardKey.gameButtonStart):
                    const ActivateIntent(),
                LogicalKeySet(LogicalKeyboardKey.arrowUp):
                    const DirectionalFocusIntent(TraversalDirection.up),
                LogicalKeySet(LogicalKeyboardKey.arrowDown):
                    const DirectionalFocusIntent(TraversalDirection.down),
                LogicalKeySet(LogicalKeyboardKey.arrowLeft):
                    const DirectionalFocusIntent(TraversalDirection.left),
                LogicalKeySet(LogicalKeyboardKey.arrowRight):
                    const DirectionalFocusIntent(TraversalDirection.right),
                LogicalKeySet(LogicalKeyboardKey.tab): const NextFocusIntent(),
                LogicalKeySet(LogicalKeyboardKey.shift, LogicalKeyboardKey.tab):
                    const PreviousFocusIntent(),
                LogicalKeySet(LogicalKeyboardKey.escape): const DismissIntent(),
                LogicalKeySet(LogicalKeyboardKey.gameButtonB):
                    const DismissIntent(),
                LogicalKeySet(LogicalKeyboardKey.goBack): const DismissIntent(),
              },
              child: child ?? const SizedBox.shrink(),
            );
          },
          home: const WithForegroundTask(child: HomePage()),
        );
      },
    );
  }
}
