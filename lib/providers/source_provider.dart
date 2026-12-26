// ========================================================================
// App source definitions, models, services, and JSON migration logic.
//
// AppSource is an abstract class with a concrete implementation for each source.
// ========================================================================

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart';

import 'dart:typed_data';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:html/dom.dart' as dom;

import 'package:material_ui/material_ui.dart';
import 'package:updatium/app_sources/apkmirror.dart';
import 'package:updatium/app_sources/apkpure.dart';
import 'package:updatium/app_sources/bitbucket.dart';
import 'package:updatium/app_sources/openapk.dart';
import 'package:updatium/app_sources/aptoide.dart';
import 'package:updatium/app_sources/codeberg.dart';
import 'package:updatium/app_sources/direct_apk_link.dart';
import 'package:updatium/app_sources/fdroid.dart';
import 'package:updatium/app_sources/fdroidrepo.dart';
import 'package:updatium/app_sources/gitea.dart';
import 'package:updatium/app_sources/github.dart';
import 'package:updatium/app_sources/gitlab.dart';
import 'package:updatium/app_sources/huaweiappgallery.dart';
import 'package:updatium/app_sources/izzyondroid.dart';
import 'package:updatium/app_sources/html.dart';
import 'package:updatium/app_sources/jenkins.dart';
import 'package:updatium/app_sources/neutroncode.dart';
import 'package:updatium/app_sources/rustore.dart';
import 'package:updatium/app_sources/signal.dart';
import 'package:updatium/app_sources/sourceforge.dart';
import 'package:updatium/app_sources/sourcehut.dart';
import 'package:updatium/app_sources/telegramapp.dart';
import 'package:updatium/app_sources/tencent.dart';
import 'package:updatium/app_sources/whatsapp.dart';
import 'package:updatium/app_sources/uptodown.dart';
import 'package:updatium/app_sources/vivoappstore.dart';
import 'package:updatium/app_sources/vlc.dart';
import 'package:updatium/components/generated_form.dart';
import 'package:updatium/custom_errors.dart';
import 'package:updatium/providers/apps_provider.dart';
import 'package:updatium/services/githubstars.dart';
import 'package:updatium/providers/logs_provider.dart';
import 'package:updatium/providers/settings_provider.dart';
import 'package:updatium/services/slang_converter.dart';
import 'package:updatium/providers/apk_json_migration.dart';

class AppSettingSection {
  final String id;
  final String title;
  final IconData icon;
  final List<List<GeneratedFormItem>> items;
  final bool initiallyExpanded;

  const AppSettingSection({
    required this.id,
    required this.title,
    required this.icon,
    required this.items,
    this.initiallyExpanded = false,
  });
}

class AppNames {
  late String author;
  late String name;

  AppNames(this.author, this.name);

  AppNames copyWith({String? author, String? name}) {
    return AppNames(author ?? this.author, name ?? this.name);
  }
}

// ------------------------------------------------------------------------
// APKDetails
// ------------------------------------------------------------------------

class APKDetails {
  String version;
  List<MapEntry<String, String>> apkUrls;
  late AppNames names;
  late DateTime? releaseDate;
  late String? changeLog;
  late String? remoteIconURL;
  late List<MapEntry<String, String>> allAssetUrls;

  APKDetails(
    this.version,
    this.apkUrls,
    this.names, {
    this.releaseDate,
    this.changeLog,
    this.remoteIconURL,
    this.allAssetUrls = const [],
  });
}

// Centralized supported APK file extensions
const List<String> supportedApkExtensions = ['.apk', '.xapk'];

// Check if a filename has a supported APK extension (case-insensitive)
bool hasSupportedApkExtension(String filename) {
  var lower = filename.toLowerCase();
  return supportedApkExtensions.any((ext) => lower.endsWith(ext));
}

// Check if a filename ends with a specific extension (case-insensitive)
bool endsWithExtension(String filename, String extension) {
  return filename.toLowerCase().endsWith(extension.toLowerCase());
}

/// Converts a list of [MapEntry] pairs into a 2D list of strings for JSON encoding.
List<List<String>> stringMapListTo2DList(
  List<MapEntry<String, String>> mapList,
) => mapList.map((e) => [e.key, e.value]).toList();

/// Converts a 2D list (decoded from JSON) back into a list of [MapEntry] pairs.
List<MapEntry<String, String>> assumed2DlistToStringMapList(
  List<dynamic> arr,
) => arr.map((e) => MapEntry(e[0] as String, e[1] as String)).toList();

class App {
  late String id;
  late String url;
  late String author;
  late String name;
  String? installedVersion;
  late String latestVersion;
  List<MapEntry<String, String>> apkUrls = []; // Key is name, value is URL
  List<MapEntry<String, String>> otherAssetUrls = [];
  late int preferredApkIndex;
  late Map<String, dynamic> additionalSettings;
  late DateTime? lastUpdateCheck;
  bool pinned = false;
  List<String> categories;
  late DateTime? releaseDate;
  late String? changeLog;
  late String? remoteIconURL;
  late String? overrideSource;
  bool allowIdChange = false;
  String? pendingRepoRenameUrl;
  App(
    this.id,
    this.url,
    this.author,
    this.name,
    this.installedVersion,
    this.latestVersion,
    this.apkUrls,
    this.preferredApkIndex,
    this.additionalSettings,
    this.lastUpdateCheck,
    this.pinned, {
    this.categories = const [],
    this.releaseDate,
    this.changeLog,
    this.remoteIconURL,
    this.overrideSource,
    this.allowIdChange = false,
    this.otherAssetUrls = const [],
    this.pendingRepoRenameUrl,
  });

  @override
  String toString() {
    return 'ID: $id URL: $url INSTALLED: $installedVersion LATEST: $latestVersion APK: $apkUrls PREFERREDAPK: $preferredApkIndex ADDITIONALSETTINGS: ${additionalSettings.toString()} LASTCHECK: ${lastUpdateCheck.toString()} PINNED $pinned';
  }

  bool get hasPendingRepoRename =>
      pendingRepoRenameUrl != null && pendingRepoRenameUrl!.isNotEmpty;

  String? get overrideName =>
      additionalSettings['appName']?.toString().trim().isNotEmpty == true
      ? additionalSettings['appName']
      : null;

  String get finalName {
    return overrideName ?? name;
  }

  String? get overrideAuthor =>
      additionalSettings['author']?.toString().trim().isNotEmpty == true
      ? additionalSettings['author']
      : null;

  String get finalAuthor {
    return overrideAuthor ?? author;
  }

  App deepCopy() => App(
    id,
    url,
    author,
    name,
    installedVersion,
    latestVersion,
    apkUrls,
    preferredApkIndex,
    Map.from(additionalSettings),
    lastUpdateCheck,
    pinned,
    categories: categories,
    changeLog: changeLog,
    remoteIconURL: remoteIconURL,
    releaseDate: releaseDate,
    overrideSource: overrideSource,
    allowIdChange: allowIdChange,
    otherAssetUrls: otherAssetUrls,
    pendingRepoRenameUrl: pendingRepoRenameUrl,
  );

  factory App.fromJson(Map<String, dynamic> json) {
    Map<String, dynamic> originalJSON = Map.from(json);
    try {
      json = appJSONCompatibilityModifiers(json);
    } catch (e) {
      json = originalJSON;
      LogsProvider().add(
        'Error running JSON compat modifiers: ${e.toString()}: ${originalJSON.toString()}',
      );
    }
    return App(
      json['id'] as String,
      json['url'] as String,
      json['author'] as String,
      json['name'] as String,
      json['installedVersion'] == null
          ? null
          : json['installedVersion'] as String,
      (json['latestVersion'] ?? 'unknown'.t()) as String,
      assumed2DlistToStringMapList(
        jsonDecode((json['apkUrls'] ?? '[["placeholder", "placeholder"]]')),
      ),
      (json['preferredApkIndex'] ?? -1) as int,
      jsonDecode(json['additionalSettings']) as Map<String, dynamic>,
      json['lastUpdateCheck'] == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(json['lastUpdateCheck']),
      json['pinned'] ?? false,
      categories: json['categories'] != null
          ? (json['categories'] as List<dynamic>)
                .map((e) => e.toString())
                .toList()
          : json['category'] != null
          ? [json['category']?.toString() ?? '']
          : [],
      releaseDate: json['releaseDate'] == null
          ? null
          : DateTime.fromMicrosecondsSinceEpoch(json['releaseDate']),
      changeLog: json['changeLog']?.toString(),
      remoteIconURL: json['remoteIconURL']?.toString(),
      overrideSource: json['overrideSource'],
      allowIdChange: json['allowIdChange'] ?? false,
      otherAssetUrls: assumed2DlistToStringMapList(
        jsonDecode((json['otherAssetUrls'] ?? '[]')),
      ),
      pendingRepoRenameUrl: json['pendingRepoRenameUrl']?.toString(),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'url': url,
    'author': author,
    'name': name,
    'installedVersion': installedVersion,
    'latestVersion': latestVersion,
    'apkUrls': jsonEncode(stringMapListTo2DList(apkUrls)),
    'otherAssetUrls': jsonEncode(stringMapListTo2DList(otherAssetUrls)),
    'preferredApkIndex': preferredApkIndex,
    'additionalSettings': jsonEncode(additionalSettings),
    'lastUpdateCheck': lastUpdateCheck?.microsecondsSinceEpoch,
    'pinned': pinned,
    'categories': categories,
    'releaseDate': releaseDate?.microsecondsSinceEpoch,
    'changeLog': changeLog,
    'remoteIconURL': remoteIconURL,
    'overrideSource': overrideSource,
    'allowIdChange': allowIdChange,
    'pendingRepoRenameUrl': pendingRepoRenameUrl,
  };
}

/// Ensures the URL is well-formed and starts with HTTPS.
String preStandardizeUrl(String url) {
  var firstDotIndex = url.indexOf('.');
  if (!(firstDotIndex >= 0 && firstDotIndex != url.length - 1)) {
    throw UnsupportedURLError();
  }
  if (url.toLowerCase().indexOf('http://') != 0 &&
      url.toLowerCase().indexOf('https://') != 0) {
    url = 'https://$url';
  }
  var uri = Uri.tryParse(url);
  if (uri == null) {
    return url;
  }

  // Clean up duplicate/empty slashes in the path segment only, leaving query parameters/fragment intact
  var pathSegments = uri.pathSegments.where((s) => s.isNotEmpty).toList();
  var trailingSlash =
      ((uri.path.endsWith('/') || (uri.path.isEmpty && url.endsWith('/'))) &&
      uri.queryParameters.isEmpty);

  // Only normalize duplicate slashes in the scheme/host/path portion; leave the
  // query string and fragment untouched so any slashes they contain (e.g. a URL
  // passed as a query parameter) aren't mangled.
  var cleanedUri = uri.replace(pathSegments: pathSegments);

  var result = cleanedUri.toString();
  if (trailingSlash && !result.endsWith('/')) {
    result = '$result/';
  }
  return result;
}

String noAPKFound = 'noAPKFound'.t();

List<String> getLinksFromParsedHTML(
  dom.Document dom,
  RegExp hrefPattern,
  String prependToLinks,
) => dom
    .querySelectorAll('a')
    .where((element) {
      if (element.attributes['href'] == null) return false;
      return hrefPattern.hasMatch(element.attributes['href']!);
    })
    .map((e) => '$prependToLinks${e.attributes['href']!}')
    .toList();

/// Delegates to [ApkFilterService.getApkUrlsFromUrls].
Map<String, dynamic> getDefaultValuesFromFormItems(
  List<List<GeneratedFormItem>> items,
) {
  return Map.fromEntries(
    items
        .expand((row) => row)
        .map((el) => MapEntry(el.key, el.defaultValue ?? '')),
  );
}

List<MapEntry<String, String>> getApkUrlsFromUrls(List<String> urls) =>
    urls.map((e) {
      var segments = e.split('/').where((el) => el.trim().isNotEmpty).toList();
      if (segments.isEmpty) {
        return MapEntry(e, e);
      }
      var apkSegs = segments.where(hasSupportedApkExtension);
      return MapEntry(apkSegs.isNotEmpty ? apkSegs.last : segments.last, e);
    }).toList();

/// Delegates to [ApkFilterService.filterApksByArch].
Future<List<MapEntry<String, String>>> filterApksByArch(
  List<MapEntry<String, String>> apkUrls,
) async {
  if (apkUrls.length > 1) {
    var abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
    for (var abi in abis) {
      // More precise matching: look for ABI as a separate component in filename
      // Matches patterns like: arm64-v8a, _arm64-v8a, -arm64-v8a, arm64-v8a.apk
      var suffix = '';
      if (abi.toLowerCase() == 'x86') {
        suffix = r'(?!_?64)';
      } else if (abi.toLowerCase() == 'armeabi') {
        suffix = r'(?!-?v7a)';
      }
      var abiPattern = RegExp(
        r'(^|[-_\.])' + RegExp.escape(abi) + suffix + r'($|[-_\.])',
        caseSensitive: false,
      );
      var urls2 = apkUrls
          .where((element) => abiPattern.hasMatch(element.key))
          .toList();
      if (urls2.isNotEmpty && urls2.length < apkUrls.length) {
        apkUrls = urls2;
        break;
      }
    }
  }
  return apkUrls;
}

List<MapEntry<String, String>> preferApkOverXapk(
  List<MapEntry<String, String>> apkUrls,
) {
  if (apkUrls.length > 1) {
    var apks = apkUrls
        .where((e) => e.key.toLowerCase().endsWith('.apk'))
        .toList();
    var xapks = apkUrls
        .where((e) => e.key.toLowerCase().endsWith('.xapk'))
        .toList();
    var others = apkUrls
        .where(
          (e) =>
              !e.key.toLowerCase().endsWith('.apk') &&
              !e.key.toLowerCase().endsWith('.xapk'),
        )
        .toList();
    return [...apks, ...xapks, ...others];
  }
  return apkUrls;
}

String getSourceRegex(List<String> hosts) {
  return '(${hosts.join('|').replaceAll('.', '\\.')})';
}

/// Delegates to [HttpService.createHttpClient].
HttpClient createHttpClient(bool insecure) {
  final client = HttpClient();
  if (insecure) {
    client.badCertificateCallback = (
      X509Certificate cert,
      String host,
      int port,
    ) => true;
  }
  return client;
}

Future<MapEntry<Uri, MapEntry<HttpClient, HttpClientResponse>>>
sourceRequestStreamResponse(
  String method,
  String url,
  Map<String, String>? requestHeaders,
  Map<String, dynamic> additionalSettings, {
  bool followRedirects = true,
  Object? postBody,
}) async {
  var currentUrl = Uri.parse(url);
  var redirectCount = 0;
  const maxRedirects = 10;
  List<Cookie> cookies = [];
  while (redirectCount < maxRedirects) {
    var httpClient = createHttpClient(
      additionalSettings['allowInsecure'] == true,
    );
    var request = await httpClient.openUrl(method, currentUrl);
    if (requestHeaders != null) {
      requestHeaders.forEach((key, value) {
        request.headers.set(key, value);
      });
    }
    request.cookies.addAll(cookies);
    request.followRedirects = false;
    if (postBody != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(postBody));
    }
    final response = await request.close();

    if (followRedirects &&
        (response.statusCode >= 300 && response.statusCode <= 399)) {
      final location = response.headers.value(HttpHeaders.locationHeader);
      if (location != null) {
        currentUrl = Uri.parse(ensureAbsoluteUrl(location, currentUrl));
        redirectCount++;
        cookies = response.cookies;
        httpClient.close();
        continue;
      }
    }

    return MapEntry(currentUrl, MapEntry(httpClient, response));
  }
  throw UpdatiumError('Too many redirects ($maxRedirects)');
}

/// Delegates to [HttpService.httpClientResponseStreamToFinalResponse].
Future<Response> httpClientResponseStreamToFinalResponse(
  HttpClient httpClient,
  String method,
  String url,
  HttpClientResponse response,
) async {
  final bytes = (await response.fold<BytesBuilder>(
    BytesBuilder(),
    (b, d) => b..add(d),
  )).toBytes();

  final headers = <String, String>{};
  response.headers.forEach((name, values) {
    headers[name] = values.join(', ');
  });

  httpClient.close();

  return Response.bytes(
    bytes,
    response.statusCode,
    headers: headers,
    request: Request(method, Uri.parse(url)),
  );
}

// ========================================================================
// AppSource — abstract base class for all app sources.
// ========================================================================

abstract class AppSource {
  List<String> hosts = [];
  bool hostChanged = false;
  bool hostIdenticalDespiteAnyChange = false;
  late String name;
  bool enforceTrackOnly = false;
  bool changeLogIfAnyIsMarkDown = true;
  bool changeLogPageIsStandardUrl = false;
  bool appIdInferIsOptional = false;
  bool inferAppIdFromUrlPath = false;
  bool allowSubDomains = false;
  bool naiveStandardVersionDetection = false;
  bool allowOverride = true;
  bool neverAutoSelect = false;
  bool showReleaseDateAsVersionToggle = false;
  bool versionDetectionDisallowed = false;
  bool suppressStandardVersionExtraction = false;
  List<String> excludeCommonSettingKeys = [];
  bool urlsAlwaysHaveExtension = false;
  bool allowIncludeZips = false;
  bool allowIncludeTarballs = false;
  bool isOpenSource = false;
  bool isOfficial = false;
  String get sourceIdentifier => runtimeType.toString();

  AppSource() {
    name = runtimeType.toString();
  }

  void overrideAdditionalAppSpecificSourceAgnosticSettingSwitch(
    String key, {
    bool disabled = true,
    bool defaultValue = true,
  }) {
    additionalAppSpecificSettingsNeverUseDirectly =
        additionalAppSpecificSettingsNeverUseDirectly.map((e) {
          return e.map((e2) {
            if (e2.key == key && e2 is GeneratedFormSwitch) {
              e2.disabled = disabled;
              e2.defaultValue = defaultValue;
            }
            return e2;
          }).toList();
        }).toList();
  }

  String standardizeUrl(String url) {
    url = preStandardizeUrl(url);
    if (!hostChanged) {
      url = sourceSpecificStandardizeURL(url);
    }
    return url;
  }

  Future<Map<String, String>?> getRequestHeaders(
    Map<String, dynamic> additionalSettings,
    String url, {
    bool forAPKDownload = false,
  }) async {
    return null;
  }

  App postProcessApp(App app) {
    return app;
  }

  App endOfGetAppChanges(App app) {
    return app;
  }

  Future<Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Object? postBody,
  }) async {
    final sp = SettingsProvider();
    await sp.initializeSettings();
    final additionalSettingsPlusSourceConfig = {
      ...additionalSettings,
      ...(await getSourceConfigValues(additionalSettings, sp)),
    };
    url = await generalReqPrefetchModifier(
      url,
      additionalSettingsPlusSourceConfig,
    );
    var method = postBody == null ? 'GET' : 'POST';
    var requestHeaders =
        await getRequestHeaders(additionalSettingsPlusSourceConfig, url) ?? {};

    var streamedResponseUrlWithResponseAndClient =
        await sourceRequestStreamResponse(
          method,
          url,
          requestHeaders,
          additionalSettingsPlusSourceConfig,
          followRedirects: followRedirects,
          postBody: postBody,
        );

    var response = await httpClientResponseStreamToFinalResponse(
      streamedResponseUrlWithResponseAndClient.value.key,
      method,
      streamedResponseUrlWithResponseAndClient.key.toString(),
      streamedResponseUrlWithResponseAndClient.value.value,
    );
    return response;
  }

  void runOnAddAppInputChange(String inputUrl) {
    //
  }

  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    throw NotImplementedError();
  }

  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) {
    throw NotImplementedError();
  }

  // Some additional data may be needed for Apps regardless of Source
  List<List<GeneratedFormItem>>
  additionalAppSpecificSettingsNeverUseDirectly = [
    [GeneratedFormTextField('appName', label: 'appName'.t(), required: false)],
    [GeneratedFormTextField('author', label: 'author'.t(), required: false)],
    [
      GeneratedFormTextField(
        'app.url',
        label: 'trackedURL'.t(),
        required: true,
        hint: 'https://github.com/author/app',
        additionalValidators: [(value) => httpUrlValidator(value)],
      ),
    ],
    [GeneratedFormTextField('about', label: 'about'.t(), required: false)],
    [
      GeneratedFormTextField(
        'iconURL',
        label: 'iconURL'.t(),
        required: false,
        hint: 'https://example.com/icon.png',
        additionalValidators: [(value) => httpUrlValidator(value)],
      ),
    ],
    [
      GeneratedFormSwitch(
        'trackOnly',
        label: 'trackOnly'.t(),
        defaultValue: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'refreshBeforeDownload',
        label: 'refreshBeforeDownload'.t(),
        defaultValue: true,
      ),
    ],

    [
      GeneratedFormSwitch(
        'versionDetection',
        label: 'versionDetectionExplanation'.t(),
        defaultValue: true,
      ),
    ],
    [
      GeneratedFormSwitch(
        'useVersionCodeAsOSVersion',
        label: 'useVersionCodeAsOSVersion'.t(),
        defaultValue: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'autoApkFilterByArch',
        label: 'autoApkFilterByArch'.t(),
        defaultValue: true,
      ),
    ],
    [
      GeneratedFormTextField(
        'apkFilterRegEx',
        label: 'filterAPKsByRegEx'.t(),
        required: false,
        additionalValidators: [(value) => regExValidator(value)],
      ),
    ],
    [
      GeneratedFormSwitch(
        'invertAPKFilter',
        label: '${'invertRegEx'.t()} (${'filterAPKsByRegEx'.t()})',
        defaultValue: false,
      ),
    ],

    [
      GeneratedFormSwitch(
        'exemptFromBackgroundUpdates',
        label: 'exemptFromBackgroundUpdates'.t(),
        defaultValue: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'skipUpdateNotifications',
        label: 'skipUpdateNotifications'.t(),
        defaultValue: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'stayOneVersionBehind',
        label: 'stayOneVersionBehind'.t(),
        defaultValue: false,
      ),
    ],

    [
      GeneratedFormSwitch(
        'shizukuPretendToBeGooglePlay',
        label: 'shizukuPretendToBeGooglePlay'.t(),
        defaultValue: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'allowInsecure',
        label: 'allowInsecure'.t(),
        defaultValue: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'trySelectingSuggestedVersionCode',
        label: 'trySelectingSuggestedVersionCode'.t(),
        defaultValue: true,
      ),
    ],
    [
      GeneratedFormSwitch(
        'useFirstApkOfVersion',
        label: 'useFirstApkOfVersion'.t(),
        defaultValue: false,
      ),
    ],
    [
      GeneratedFormDropdown(
        'sortMethodChoice',
        [
          MapEntry('date', 'releaseDate'.t()),
          MapEntry('smartname', 'smartname'.t()),
          MapEntry('none', 'none'.t()),
          MapEntry(
            'smartname-datefallback',
            '${'smartname'.t()} x ${'releaseDate'.t()}',
          ),
          MapEntry('name', 'name'.t()),
        ],
        label: 'sortMethod'.t(),
        defaultValue: 'date',
      ),
    ],
    [
      GeneratedFormTextField(
        'versionExtractionRegEx',
        label: 'trimVersionString'.t(),
        required: false,
        additionalValidators: [(value) => regExValidator(value)],
      ),
    ],
    [
      GeneratedFormTextField(
        'matchGroupToUse',
        label: 'matchGroupToUseForX'.t(args: ['trimVersionString'.t()]),
        required: false,
        hint: '\$0',
      ),
    ],
    [
      GeneratedFormTextField(
        'filterReleaseTitlesByRegEx',
        label: 'filterReleaseTitlesByRegEx'.t(),
        required: false,
        additionalValidators: [
          (value) {
            return regExValidator(value);
          },
        ],
      ),
    ],
    [
      GeneratedFormTextField(
        'filterReleaseNotesByRegEx',
        label: 'filterReleaseNotesByRegEx'.t(),
        required: false,
        additionalValidators: [
          (value) {
            return regExValidator(value);
          },
        ],
      ),
    ],
  ];

  // Different Sources may need different kinds of additional data for Apps
  List<List<GeneratedFormItem>> additionalSourceAppSpecificSettingFormItems =
      [];

  /// Combines per-source form items with the common app-setting form items,
  /// interspersing conditional items (zip/tarball options, version toggles) and
  /// filtering out excluded keys. Cloned so that callers cannot mutate the
  /// shared source-owned form items. Rebuilt on every access so that labels
  /// pick up the current locale via tr().
  List<List<GeneratedFormItem>> get combinedAppSpecificSettingFormItems {
    if (versionDetectionDisallowed) {
      overrideAdditionalAppSpecificSourceAgnosticSettingSwitch(
        'versionDetection',
        disabled: true,
        defaultValue: false,
      );
      overrideAdditionalAppSpecificSourceAgnosticSettingSwitch(
        'useVersionCodeAsOSVersion',
        disabled: true,
        defaultValue: false,
      );
    }

    var agnosticItems = cloneFormItems(
      additionalAppSpecificSettingsNeverUseDirectly,
    );

    final versionDetectionIdx = agnosticItems.indexWhere(
      (row) => row.any((item) => item.key == 'versionDetection'),
    );
    if (showReleaseDateAsVersionToggle &&
        versionDetectionIdx >= 0 &&
        !agnosticItems.any(
          (row) => row.any((item) => item.key == 'releaseDateAsVersion'),
        )) {
      agnosticItems.insert(versionDetectionIdx + 1, [
        GeneratedFormSwitch(
          'releaseDateAsVersion',
          label: '${'releaseDateAsVersion'.t()} (${'pseudoVersion'.t()})',
          defaultValue: false,
        ),
      ]);
    }

    agnosticItems = agnosticItems
        .map(
          (e) => e
              .where((ee) => !excludeCommonSettingKeys.contains(ee.key))
              .toList(),
        )
        .where((e) => e.isNotEmpty)
        .toList();

    final moreConditionalItems = <List<GeneratedFormItem>>[];
    if (allowIncludeZips) {
      moreConditionalItems.addAll([
        [
          GeneratedFormSwitch(
            'includeZips',
            label: 'includeZips'.t(),
            defaultValue: false,
          ),
        ],
        [
          GeneratedFormTextField(
            'zippedApkFilterRegEx',
            label: 'zippedApkFilterRegEx'.t(),
            required: false,
            additionalValidators: [
              (value) {
                return regExValidator(value);
              },
            ],
          ),
        ],
      ]);
    }

    if (allowIncludeTarballs) {
      moreConditionalItems.addAll([
        [
          GeneratedFormSwitch(
            'includeTarballs',
            label: 'includeTarballs'.t(),
            defaultValue: false,
          ),
        ],
        [
          GeneratedFormTextField(
            'tarballedApkFilterRegEx',
            label: t('tarballedApkFilterRegEx'),
            required: false,
            additionalValidators: [
              (value) {
                return regExValidator(value);
              },
            ],
          ),
        ],
      ]);
    }

    return [
      // Clone so callers (e.g. the add-app form pre-filling default values)
      // can't mutate the source-owned items. Sources are now cached/shared, so
      // an in-place edit here would otherwise leak across apps.
      ...cloneFormItems(additionalSourceAppSpecificSettingFormItems),
      ...agnosticItems,
      ...moreConditionalItems,
    ];
  }

  List<AppSettingSection> get groupedAppSpecificSettingFormItems {
    final allItems = combinedAppSpecificSettingFormItems;
    final sourceItems = cloneFormItems(
      additionalSourceAppSpecificSettingFormItems,
    );
    final sourceCount = sourceItems.length;
    final remaining = allItems.skip(sourceCount).toList();

    const appInfoKeys = {'appName', 'author', 'app.url', 'about', 'iconURL'};
    const versionKeys = {
      'versionDetection',
      'releaseDateAsVersion',
      'useVersionCodeAsOSVersion',
    };
    const filterKeys = {
      'autoApkFilterByArch',
      'apkFilterRegEx',
      'invertAPKFilter',
      'includeZips',
      'zippedApkFilterRegEx',
      'includeTarballs',
      'tarballedApkFilterRegEx',
    };

    final appInfoItems = <List<GeneratedFormItem>>[];
    final versionItems = <List<GeneratedFormItem>>[];
    final filterItems = <List<GeneratedFormItem>>[];
    final behaviorItems = <List<GeneratedFormItem>>[];

    for (final row in remaining) {
      if (row.any((item) => appInfoKeys.contains(item.key))) {
        appInfoItems.add(row);
      } else if (row.any((item) => versionKeys.contains(item.key))) {
        versionItems.add(row);
      } else if (row.any((item) => filterKeys.contains(item.key))) {
        filterItems.add(row);
      } else {
        behaviorItems.add(row);
      }
    }

    return [
      if (appInfoItems.isNotEmpty)
        AppSettingSection(
          id: 'appDetails',
          title: 'appDetails'.t(),
          icon: Icons.info_outline,
          items: appInfoItems,
          initiallyExpanded: true,
        ),
      if (sourceItems.isNotEmpty)
        AppSettingSection(
          id: 'source',
          title: t('additionalOptsFor', args: [name]),
          icon: Icons.extension,
          items: sourceItems,
          initiallyExpanded: true,
        ),
      if (versionItems.isNotEmpty)
        AppSettingSection(
          id: 'versionDetection',
          title: 'versionDetection'.t(),
          icon: Icons.tag,
          items: versionItems,
        ),
      if (filterItems.isNotEmpty)
        AppSettingSection(
          id: 'apkFilter',
          title: 'apkFilter'.t(),
          icon: Icons.filter_alt_outlined,
          items: filterItems,
        ),
      if (behaviorItems.isNotEmpty)
        AppSettingSection(
          id: 'behavior',
          title: 'updates'.t(),
          icon: Icons.tune,
          items: behaviorItems,
        ),
    ];
  }

  bool get hasAppSpecificSettings =>
      combinedAppSpecificSettingFormItems.isNotEmpty;

  /// Flattened, read-only view of [combinedAppSpecificSettingFormItems],
  /// used by callers that only need to enumerate keys without cloning.
  List<GeneratedFormItem> get flatCombinedFormItemsReadOnly =>
      combinedAppSpecificSettingFormItems.expand((row) => row).toList();

  /// Source-level additional settings (not specific to Apps) backed by [SettingsProvider].
  /// If the source has been overridden, per-app additional settings take precedence.
  List<GeneratedFormItem> sourceConfigSettingFormItems = [];
  Future<Map<String, String>> getSourceConfigValues(
    Map<String, dynamic> additionalSettings,
    SettingsProvider settingsProvider,
  ) async {
    final Map<String, String> results = {};
    for (var e in sourceConfigSettingFormItems) {
      var val = hostChanged && !hostIdenticalDespiteAnyChange
          ? additionalSettings[e.key]
          : (additionalSettings[e.key] is String &&
                (additionalSettings[e.key] as String).isNotEmpty)
          ? additionalSettings[e.key]
          : (e is GeneratedFormSwitch
                ? settingsProvider.getSettingBool(e.key).toString()
                : settingsProvider.getSettingString(e.key));
      if (val != null) {
        if (e is GeneratedFormSwitch) {
          val = val.toString();
        }
        results[e.key] = val;
      }
    }
    return results;
  }

  String? changeLogPageFromStandardUrl(String standardUrl) {
    return changeLogPageIsStandardUrl ? standardUrl : null;
  }

  Future<String?> getSourceNote() async {
    return null;
  }

  Future<String> assetUrlPrefetchModifier(
    String assetUrl,
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    return assetUrl;
  }

  Future<String> generalReqPrefetchModifier(
    String reqUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    return reqUrl;
  }

  bool canSearch = false;
  bool includeAdditionalOptsInMainSearch = false;
  List<GeneratedFormItem> searchQuerySettingFormItems = [];

  Future<Map<String, List<String>>> search(
    String query, {
    Map<String, dynamic> querySettings = const {},
  }) {
    throw NotImplementedError();
  }

  Future<String?> tryInferringAppId(
    String standardUrl, {
    Map<String, dynamic> additionalSettings = const {},
  }) async {
    return null;
  }
}

/// Delegates to [HttpService.getHttpError].
UpdatiumError getUpdatiumHttpError(Response res) {
  return UpdatiumError(
    (res.reasonPhrase != null &&
            res.reasonPhrase != null &&
            res.reasonPhrase!.isNotEmpty)
        ? res.reasonPhrase!
        : t('errorWithHttpStatusCode', args: [res.statusCode.toString()]),
  );
}

// ========================================================================
// MassAppUrlSource — abstract base for mass URL import sources.
// ========================================================================

abstract class MassAppUrlSource {
  String get name;
  List<String> get requiredArgs;
  Future<Map<String, List<String>>> getUrlsWithDescriptions(List<String> args);
}

String? regExValidator(String? value) {
  if (value == null || value.isEmpty) {
    return null;
  }
  try {
    RegExp(value);
  } catch (e) {
    return 'invalidRegEx'.t();
  }
  return null;
}

String? httpUrlValidator(String? value) {
  if (value == null || value.trim().isEmpty) {
    return null;
  }
  final uri = Uri.tryParse(value.trim());
  if (uri == null ||
      !(uri.scheme == 'http' || uri.scheme == 'https') ||
      uri.host.isEmpty) {
    return 'invalidInput'.t();
  }
  return null;
}

String? intValidator(String? value, {bool positive = false}) {
  if (value == null) {
    return 'invalidInput'.t();
  }
  var num = int.tryParse(value);
  if (num == null) {
    return 'invalidInput'.t();
  }
  if (positive && num <= 0) {
    return 'invalidInput'.t();
  }
  return null;
}

bool isTempId(App app) {
  return RegExp(r'^[0-9]+$').hasMatch(app.id) ||
      RegExp(r'^[0-9a-f]{12}$').hasMatch(app.id);
}

String? replaceMatchGroupsInString(RegExpMatch match, String matchGroupString) {
  if (RegExp(r'^\d+$').hasMatch(matchGroupString)) {
    matchGroupString = '\$$matchGroupString';
  }
  // Regular expression to match numbers in the input string
  final pattern = RegExp(r'(\\)?\$(\d+)');
  if (!pattern.hasMatch(matchGroupString)) {
    return null;
  }
  return matchGroupString.replaceAllMapped(pattern, (m) {
    final backslash = m.group(1);
    final groupIndexStr = m.group(2)!;
    final groupIndex = int.parse(groupIndexStr);

    if (backslash != null) {
      // Escaped, e.g., \$1 -> return $1
      return '\$$groupIndexStr';
    } else {
      // Not escaped, replace with match group if in range
      if (groupIndex <= match.groupCount) {
        return match.group(groupIndex) ?? '';
      }
      return '';
    }
  });
}

String? extractVersion(
  String? versionExtractionRegEx,
  String? matchGroupString,
  String stringToCheck,
) {
  if (versionExtractionRegEx?.isNotEmpty == true) {
    String? version = stringToCheck;
    var match = RegExp(versionExtractionRegEx!).allMatches(version);
    if (match.isEmpty) {
      throw NoVersionError();
    }
    matchGroupString = matchGroupString?.trim() ?? '';
    if (matchGroupString.isEmpty) {
      matchGroupString = "0";
    }
    version = replaceMatchGroupsInString(match.last, matchGroupString);
    if (version?.isNotEmpty != true) {
      throw NoVersionError();
    }
    return version!;
  } else {
    return null;
  }
}

/// Delegates to [ApkFilterService.filterApks].
List<MapEntry<String, String>> filterApks(
  List<MapEntry<String, String>> apkUrls,
  String? apkFilterRegEx,
  bool? invert,
) {
  if (apkFilterRegEx?.isNotEmpty == true) {
    var reg = RegExp(apkFilterRegEx!);
    apkUrls = apkUrls.where((element) {
      var hasMatch = reg.hasMatch(element.key);
      return invert == true ? !hasMatch : hasMatch;
    }).toList();
  }
  return apkUrls;
}

bool isEnglish() => 'and'.t() == 'and'; // Quick hack, find a better way
String lowerCaseIfEnglish(String str) => isEnglish() ? str.toLowerCase() : str;

/// Returns true when the app uses pseudo-versioning (track-only or disabled version detection).
bool isVersionPseudo(App app) =>
    app.additionalSettings['trackOnly'] == true ||
    (app.installedVersion != null &&
        app.additionalSettings['versionDetection'] != true);

// ========================================================================
// SourceProvider — singleton that manages available AppSource instances,
// URL-to-source resolution, and app construction from URLs.
// ========================================================================

class SourceProvider {
  // Cache for compiled regex patterns to avoid recreating them on every call
  final Map<String, RegExp> _regexCache = {};

  static final SourceProvider _instance = SourceProvider._();
  factory SourceProvider() => _instance;
  SourceProvider._();

  // Builds a fresh set of source instances. Adding a source here makes it
  // available via the service. Kept private so callers go through [sources]
  // (cached) or, when per-call mutation is needed, [_buildSources] directly.
  List<AppSource> _buildSources() => [
    GitHub(),
    GitLab(),
    Bitbucket(),
    Codeberg(),
    Gitea(),
    FDroid(),
    FDroidRepo(),
    IzzyOnDroid(),
    SourceHut(),
    APKPure(),
    OpenAPK(),
    Aptoide(),
    Uptodown(),
    HuaweiAppGallery(),
    Tencent(),
    VivoAppStore(),
    RuStore(),
    SourceForge(),
    Jenkins(),
    APKMirror(),
    TelegramApp(),
    WhatsAppApp(),
    NeutronCode(),
    DirectAPKLink(),
    Signal(),
    VLC(),
    HTML(), // This should ALWAYS be the last option as they were tried in order
  ];

  /// Cached, read-only source list built lazily by [_buildSources].
  /// Because sources are immutable after construction, the cache is safe.
  static List<AppSource>? _cachedSources;
  List<AppSource> get sources => _cachedSources ??= _buildSources();

  /// Add mass URL source classes here so they are available via the service.
  List<MassAppUrlSource> massUrlSources = [GitHubStars()];

  // Helper method to check if a source exists without throwing an error
  bool sourceExists(String? overrideSource) {
    if (overrideSource == null) return true;
    return sources.any((e) => e.runtimeType.toString() == overrideSource);
  }

  AppSource getSource(String url, {String? overrideSource}) {
    url = preStandardizeUrl(url);
    if (overrideSource != null) {
      // The override path mutates the chosen source's host config, so build a
      // throwaway instance here rather than touching the shared cache.
      final srcs = _buildSources().where(
        (e) => e.sourceIdentifier == overrideSource,
      );
      if (srcs.isEmpty) {
        throw UnsupportedURLError();
      }
      final res = srcs.first;
      final originalHosts = res.hosts;
      final newHost = Uri.parse(url).host;
      res.hosts = [newHost];
      res.hostChanged = true;
      if (originalHosts.contains(newHost)) {
        res.hostIdenticalDespiteAnyChange = true;
      }
      return res;
    }
    // The non-override path is read-only, so reuse the cached source set.
    final allSources = sources;
    AppSource? source;
    for (var s in allSources.where((element) => element.hosts.isNotEmpty)) {
      // A non-match here is expected control flow during source auto-detection,
      // so failures are intentionally not logged (they are just noise).
      try {
        if (RegExp(
          '^${s.allowSubDomains ? '([^\\.]+\\.)*' : '(www\\.)?'}(${getSourceRegex(s.hosts)})\$',
        ).hasMatch(Uri.parse(url).host)) {
          source = s;
          break;
        }
      } catch (e) {
        // Ignore and try the next source.
      }
    }
    if (source == null) {
      for (var s in allSources.where(
        (element) => element.hosts.isEmpty && !element.neverAutoSelect,
      )) {
        // As above, hostless sources are tried in order until one accepts the
        // URL; a rejection is normal and must not be logged as an error.
        try {
          s.sourceSpecificStandardizeURL(url, forSelection: true);
          source = s;
          break;
        } catch (e) {
          // Ignore and try the next source.
        }
      }
    }
    if (source == null) {
      throw UnsupportedURLError();
    }
    return source;
  }

  bool ifRequiredAppSpecificSettingsExist(AppSource source) {
    for (var row in source.combinedAppSpecificSettingFormItems) {
      for (var element in row) {
        if (element is GeneratedFormTextField && element.required) {
          return true;
        }
      }
    }
    return false;
  }

  /// Helper method for common URL standardization pattern
  /// Matches URL against a regex pattern and returns the matched portion
  /// Throws InvalidURLError if no match is found
  /// If transform is provided, applies transformation to the matched URL
  String standardizeUrlWithRegex(
    String url,
    String pattern, {
    String? sourceName,
    String Function(String, RegExpMatch)? transform,
  }) {
    // Use cached regex if available, otherwise compile and cache it
    RegExp standardUrlRegEx = _regexCache.putIfAbsent(
      pattern,
      () => RegExp(pattern, caseSensitive: false),
    );
    RegExpMatch? match = standardUrlRegEx.firstMatch(url);
    if (match == null) {
      if (sourceName != null) {
        throw InvalidURLError(sourceName);
      }
      throw UnsupportedURLError();
    }
    String result = match.group(0)!;
    if (transform != null) {
      result = transform(result, match);
    }
    return result;
  }

  /// Helper method to extract app names from a standard URL
  /// Assumes format: https://host/author/name or similar
  /// If nameIndex is null, joins all parts from authorIndex+1 onwards
  AppNames getAppNamesFromUrl(
    String standardUrl, {
    int authorIndex = 0,
    int? nameIndex,
  }) {
    String temp = standardUrl.substring(standardUrl.indexOf('://') + 3);
    List<String> names = temp.substring(temp.indexOf('/') + 1).split('/');
    String name = nameIndex != null
        ? names[nameIndex]
        : names.sublist(authorIndex + 1).join('/');
    return AppNames(names[authorIndex], name);
  }

  String generateTempID(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) => (standardUrl + additionalSettings.toString()).hashCode.toString();

  Future<App> getApp(
    AppSource source,
    String url,
    Map<String, dynamic> additionalSettings, {
    App? currentApp,
    bool trackOnlyOverride = false,
    bool sourceIsOverriden = false,
    bool inferAppIdIfOptional = false,
  }) async {
    additionalSettings = Map<String, dynamic>.from(additionalSettings);
    if (trackOnlyOverride || source.enforceTrackOnly) {
      additionalSettings['trackOnly'] = true;
    }
    final trackOnly = additionalSettings['trackOnly'] == true;
    // A user-edited tracked URL replaces the original; it's consumed here so
    // the final App.url (standardUrl) is the single source of truth.
    final String standardUrl = source.standardizeUrl(url);
    APKDetails apk = await source.getLatestAPKDetails(
      standardUrl,
      additionalSettings,
    );

    if (source.runtimeType !=
            HTML().runtimeType && // Some sources do it separately
        source.runtimeType != SourceForge().runtimeType) {
      String? extractedVersion = extractVersion(
        additionalSettings['versionExtractionRegEx'] as String?,
        additionalSettings['matchGroupToUse'] as String?,
        apk.version,
      );
      if (extractedVersion != null) {
        apk.version = extractedVersion;
      }
    }

    if (additionalSettings['releaseDateAsVersion'] == true &&
        apk.releaseDate != null) {
      apk.version = apk.releaseDate!.microsecondsSinceEpoch.toString();
    }
    apk.apkUrls = filterApks(
      apk.apkUrls,
      additionalSettings['apkFilterRegEx'],
      additionalSettings['invertAPKFilter'],
    );
    if (apk.apkUrls.isEmpty && !trackOnly) {
      throw NoAPKError();
    }
    if (additionalSettings['autoApkFilterByArch'] == true) {
      apk.apkUrls = await filterApksByArch(apk.apkUrls);
    }
    var sp = SettingsProvider();
    await sp.initializeSettings();
    if (sp.preferApkOverXapk) {
      apk.apkUrls = preferApkOverXapk(apk.apkUrls);
    }
    var name = currentApp != null ? currentApp.name.trim() : '';
    name = name.isNotEmpty ? name : apk.names.name;
    if (additionalSettings['appName'] != null &&
        (additionalSettings['appName'].toString().trim().isEmpty ||
            additionalSettings['appName'].toString().trim() == name)) {
      additionalSettings.remove('appName');
    }
    if (additionalSettings['author'] != null &&
        (additionalSettings['author'].toString().trim().isEmpty ||
            additionalSettings['author'].toString().trim() ==
                apk.names.author)) {
      additionalSettings.remove('author');
    }
    final iconURL = additionalSettings['iconURL']?.toString().trim();
    if (iconURL == null || iconURL.isEmpty) {
      additionalSettings.remove('iconURL');
    }
    App finalApp = App(
      currentApp?.id ??
          ((additionalSettings['appId'] != null)
              ? additionalSettings['appId']
              : null) ??
          (!trackOnly &&
                  (!source.appIdInferIsOptional ||
                      (source.appIdInferIsOptional && inferAppIdIfOptional))
              ? await source.tryInferringAppId(
                  standardUrl,
                  additionalSettings: additionalSettings,
                )
              : null) ??
          generateTempID(standardUrl, additionalSettings),
      standardUrl,
      apk.names.author,
      name,
      currentApp?.installedVersion,
      apk.version,
      apk.apkUrls,
      apk.apkUrls.length - 1 >= 0 ? apk.apkUrls.length - 1 : 0,
      additionalSettings,
      DateTime.now(),
      currentApp?.pinned ?? false,
      categories: currentApp?.categories ?? const [],
      releaseDate: apk.releaseDate,
      changeLog: apk.changeLog,
      remoteIconURL: (iconURL != null && iconURL.isNotEmpty)
          ? iconURL
          : apk.remoteIconURL,
      overrideSource: sourceIsOverriden
          ? source.sourceIdentifier
          : currentApp?.overrideSource,
      allowIdChange:
          currentApp?.allowIdChange ??
          (trackOnly || (source.appIdInferIsOptional && inferAppIdIfOptional)), // Optional ID inferring may be incorrect - allow correction on first install
      otherAssetUrls: apk.allAssetUrls
          .where((a) => apk.apkUrls.indexWhere((p) => a.key == p.key) < 0)
          .toList(),
    );
    return source.postProcessApp(finalApp);
  }

  // Returns errors in [results, errors] instead of throwing them
  Future<List<dynamic>> getAppsByURLNaive(
    List<String> urls, {
    List<String> alreadyAddedUrls = const [],
    AppSource? sourceOverride,
    Future<String?> Function(App app)? onDuplicate,
  }) async {
    final List<App> apps = [];
    final Map<String, dynamic> errors = {};

    // Get existing apps to check for duplicates
    final appsProvider = AppsProvider();
    final existingUrls = appsProvider
        .getAppValues()
        .map((e) => e.app.url)
        .toList();
    final added = <String>[...alreadyAddedUrls, ...existingUrls];
    for (var url in urls) {
      try {
        final isDuplicate = added.contains(url);
        if (isDuplicate && onDuplicate == null) {
          throw UpdatiumError('appAlreadyAdded'.t());
        }
        final source = sourceOverride ?? getSource(url);
        final app = await getApp(
          source,
          url,
          sourceIsOverriden: sourceOverride != null,
          getDefaultValuesFromFormItems(
            source.combinedAppSpecificSettingFormItems,
          ),
        );
        if (isDuplicate) {
          final newName = await onDuplicate!(app);
          if (newName == null) continue;
          app.additionalSettings['appName'] = newName;
          app.additionalSettings['trackOnly'] = true;
        }
        apps.add(app);
      } catch (e) {
        errors.addAll(<String, dynamic>{url: e});
      }
    }
    return [apps, errors];
  }
}

class NotImplementedError extends UpdatiumError {
  NotImplementedError() : super('functionNotImplemented'.t());
}

/// Reusable widget for selecting a source override
class SourceOverrideDropdown extends StatefulWidget {
  final String? selectedOverride;
  final AppSource? pickedSource;
  final Function(String?) onSelectionChanged;
  final TextEditingController controller;

  const SourceOverrideDropdown({
    super.key,
    required this.selectedOverride,
    required this.pickedSource,
    required this.onSelectionChanged,
    required this.controller,
  });

  @override
  State<SourceOverrideDropdown> createState() => _SourceOverrideDropdownState();
}

class _SourceOverrideDropdownState extends State<SourceOverrideDropdown> {
  late SourceProvider sourceProvider;

  @override
  void initState() {
    super.initState();
    sourceProvider = SourceProvider();
    _updateController();
  }

  @override
  void didUpdateWidget(SourceOverrideDropdown oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedOverride != widget.selectedOverride) {
      _updateController();
    }
  }

  void _updateController() {
    if (widget.selectedOverride == null || widget.selectedOverride == '') {
      widget.controller.text = 'none'.t();
      return;
    }
    if (sourceProvider.sources.isEmpty) {
      widget.controller.text = 'none'.t();
      return;
    }
    AppSource? selectedSource;
    try {
      selectedSource = sourceProvider.sources.firstWhere(
        (s) => s.runtimeType.toString() == widget.selectedOverride,
      );
    } catch (e) {
      selectedSource = null;
    }
    if (selectedSource != null) {
      widget.controller.text = selectedSource.name;
    } else {
      widget.controller.text = 'none'.t();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              child: MenuAnchor(
                builder: (context, controller, child) {
                  return TextField(
                    controller: widget.controller,
                    readOnly: true,
                    decoration: InputDecoration(
                      labelText: 'overrideSource'.t(),
                      suffixIcon: const Icon(Icons.arrow_drop_down),
                    ),
                    onTap: () {
                      if (controller.isOpen) {
                        controller.close();
                      } else {
                        controller.open();
                      }
                    },
                  );
                },
                menuChildren: [
                  MenuItemButton(
                    onPressed: () {
                      widget.onSelectionChanged(null);
                    },
                    child: Text('none'.t()),
                  ),
                  ...sourceProvider.sources
                      .where(
                        (s) =>
                            s.allowOverride ||
                            (widget.pickedSource != null &&
                                widget.pickedSource.runtimeType ==
                                    s.runtimeType),
                      )
                      .map(
                        (s) => MenuItemButton(
                          onPressed: () {
                            widget.onSelectionChanged(s.runtimeType.toString());
                          },
                          child: Text(s.name),
                        ),
                      ),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }
}
