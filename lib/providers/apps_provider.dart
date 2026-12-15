// Manages state related to the list of Apps tracked by Updatium,
// Exposes related functions such as those used to add, remove, download, and install Apps.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:updatium/utils/dynamic_color_m3e_bridge.dart';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/services.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:crypto/crypto.dart';

import 'dart:typed_data';

import 'package:android_intent_plus/flag.dart';
import 'package:android_package_installer/android_package_installer.dart';
import 'package:android_package_manager/android_package_manager.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:http/io_client.dart';
import 'package:http/http.dart' as http;
import 'package:updatium/app_sources/direct_apk_link.dart';
import 'package:updatium/custom_errors.dart';
import 'package:updatium/main.dart';
import 'package:updatium/providers/logs_provider.dart';
import 'package:updatium/providers/notifications_provider.dart';
import 'package:updatium/providers/settings_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:provider/provider.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter_fgbg/flutter_fgbg.dart';
import 'package:updatium/providers/source_provider.dart';
import 'package:updatium/providers/source_provider.dart' as source_provider;
import 'package:android_intent_plus/android_intent.dart';
import 'package:flutter_archive/flutter_archive.dart';
import 'package:archive/archive.dart' as archive;
import 'package:share_plus/share_plus.dart';
import 'package:docman/docman.dart';
import 'package:shizuku_apk_installer/shizuku_apk_installer.dart';
import 'package:updatium/services/slang_converter.dart';
import 'package:path/path.dart' as path;

final pm = AndroidPackageManager();
final packageInfoFlags = PackageInfoFlags({PMFlag.getSigningCertificates});

class AppInMemory {
  late App app;
  double? downloadProgress;
  PackageInfo? installedInfo;
  Uint8List? icon;
  // True from the moment cancelDownload() is called until the download loop
  // actually observes the cancellation flag and unwinds. Used only for
  // immediate UI feedback (e.g. disabling the cancel button); it must NOT
  // affect areDownloadsRunning(), since the underlying download/file I/O is
  // still in progress until downloadProgress itself is cleared.
  bool isCancelling = false;

  AppInMemory(this.app, this.downloadProgress, this.installedInfo, this.icon);
  AppInMemory deepCopy() =>
      AppInMemory(app.deepCopy(), downloadProgress, installedInfo, icon)
        ..isCancelling = isCancelling;

  String get name => app.overrideName ?? app.finalName;
  String get author => app.overrideAuthor ?? app.finalAuthor;

  bool get hasMultipleSigners {
    return installedInfo?.signingInfo?.hasMultipleSigners ?? false;
  }

  List<String> get certificateHashes {
    // https://developer.android.com/reference/android/content/pm/SigningInfo#getApkContentsSigners()
    final signatures = hasMultipleSigners
        ? installedInfo?.signingInfo?.apkContentSigners
        : installedInfo?.signingInfo?.signingCertificateHistory;

    return signatures?.map((signature) {
          final digest = sha256.convert(signature);
          return digest.bytes
              .map((b) => b.toRadixString(16).padLeft(2, '0').toUpperCase())
              .join(':');
        }).toList() ??
        [];
  }
}

class DownloadedApk {
  String appId;
  File file;
  DownloadedApk(this.appId, this.file);
}

enum DownloadedDirType { XAPK, ZIP, TARBALL }

class DownloadedDir {
  String appId;
  File file;
  Directory extracted;
  DownloadedDirType type;
  DownloadedDir(this.appId, this.file, this.extracted, this.type);
}

List<String> generateStandardVersionRegExStrings() {
  var basics = [
    '[0-9]+',
    '[0-9]+\\.[0-9]+',
    '[0-9]+\\.[0-9]+\\.[0-9]+',
    '[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+',
  ];
  var preSuffixes = ['-', '\\+'];
  var suffixes = ['alpha', 'beta', 'ose', '[0-9]+'];
  var finals = ['\\+[0-9]+', '[0-9]+'];
  List<String> results = [];
  for (var b in basics) {
    results.add(b);
    for (var p in preSuffixes) {
      for (var s in suffixes) {
        results.add('$b$s');
        results.add('$b$p$s');
        for (var f in finals) {
          results.add('$b$s$f');
          results.add('$b$p$s$f');
        }
      }
    }
  }
  return results;
}

List<String> standardVersionRegExStrings =
    generateStandardVersionRegExStrings();

Set<String> findStandardFormatsForVersion(String version, bool strict) {
  // If !strict, even a substring match is valid
  Set<String> results = {};
  for (var pattern in standardVersionRegExStrings) {
    if (RegExp('${strict ? '^' : ''}$pattern${strict ? '\$' : ''}')
        .hasMatch(version)) {
      results.add(pattern);
    }
  }
  return results;
}

List<String> moveStrToEnd(List<String> arr, String str, {String? strB}) {
  String? temp;
  arr.removeWhere((element) {
    bool res = element == str || element == strB;
    if (res) {
      temp = element;
    }
    return res;
  });
  if (temp != null) {
    arr = [...arr, temp!];
  }
  return arr;
}

List<MapEntry<String, int>> moveStrToEndMapEntryWithCount(
  List<MapEntry<String, int>> arr,
  MapEntry<String, int> str, {
  MapEntry<String, int>? strB,
}) {
  MapEntry<String, int>? temp;
  arr.removeWhere((element) {
    bool resA = element.key == str.key;
    bool resB = element.key == strB?.key;
    if (resA) {
      temp = str;
    } else if (resB) {
      temp = strB;
    }
    return resA || resB;
  });
  if (temp != null) {
    arr = [...arr, temp!];
  }
  return arr;
}

// Temporary workaround for Github 404 errors - Should be removed later

bool isDownloadNotFoundError(Object? error) {
  final message = error?.toString().toLowerCase() ?? '';
  return message.contains('not found') || message.contains('404');
}

Future<T> retryAfterDownloadNotFound<T>(
  Future<T> Function() attempt, {
  required Future<void> Function() refreshMetadata,
}) async {
  try {
    return await attempt();
  } catch (e) {
    if (!isDownloadNotFoundError(e)) {
      rethrow;
    }
    await refreshMetadata();
    return await attempt();
  }
}

Future<File> downloadFileWithRetry(
  String url,
  String fileName,
  bool fileNameHasExt,
  Function? onProgress,
  String destDir, {
  bool useExisting = true,
  Map<String, String>? headers,
  int retries = 3,
  bool allowInsecure = false,
  LogsProvider? logs,
  String? preFetchedExt,
}) async {
  try {
    return await downloadFile(
      url,
      fileName,
      fileNameHasExt,
      onProgress,
      destDir,
      useExisting: useExisting,
      headers: headers,
      allowInsecure: allowInsecure,
      logs: logs,
      preFetchedExt: preFetchedExt,
    );
  } catch (e) {
    if (retries > 0 &&
        (e is http.ClientException ||
            e.toString().contains('Connection closed'))) {
      await Future.delayed(const Duration(seconds: 10));
      return await downloadFileWithRetry(
        url,
        fileName,
        fileNameHasExt,
        onProgress,
        destDir,
        useExisting: useExisting,
        headers: headers,
        retries: (retries - 1),
        allowInsecure: allowInsecure,
        logs: logs,
        preFetchedExt: preFetchedExt,
      );
    } else {
      rethrow;
    }
  }
}

String hashListOfLists(List<List<int>> data) {
  var bytes = utf8.encode(jsonEncode(data));
  var digest = sha256.convert(bytes);
  var hash = digest.toString();
  return hash.hashCode.toString();
}

Future<String> checkPartialDownloadHashDynamic(
  String url, {
  int startingSize = 1024,
  int lowerLimit = 128,
  Map<String, String>? headers,
  bool allowInsecure = false,
}) async {
  for (int i = startingSize; i >= lowerLimit; i -= 256) {
    List<String> ab = await Future.wait([
      checkPartialDownloadHash(
        url,
        i,
        headers: headers,
        allowInsecure: allowInsecure,
      ),
      checkPartialDownloadHash(
        url,
        i,
        headers: headers,
        allowInsecure: allowInsecure,
      ),
    ]);
    if (ab[0] == ab[1]) {
      return ab[0];
    }
  }
  throw NoVersionError();
}

Future<String> checkPartialDownloadHash(
  String url,
  int bytesToGrab, {
  Map<String, String>? headers,
  bool allowInsecure = false,
}) async {
  var req = http.Request('GET', Uri.parse(url));
  if (headers != null) {
    req.headers.addAll(headers);
  }
  req.headers[HttpHeaders.rangeHeader] = 'bytes=0-$bytesToGrab';
  var client = IOClient(createHttpClient(allowInsecure));
  var response = await client.send(req);
  if (response.statusCode < 200 || response.statusCode > 299) {
    throw UpdatiumError(response.reasonPhrase ?? 'unexpectedError'.t());
  }
  List<List<int>> bytes = await response.stream.take(bytesToGrab).toList();
  return hashListOfLists(bytes);
}

Future<String?> checkETagHeader(
  String url, {
  Map<String, String>? headers,
  bool allowInsecure = false,
}) async {
  // Send the initial request but cancel it as soon as you have the headers
  var reqHeaders = headers ?? {};
  var req = http.Request('GET', Uri.parse(url));
  req.headers.addAll(reqHeaders);
  var client = IOClient(createHttpClient(allowInsecure));
  http.StreamedResponse response = await client.send(req);
  var resHeaders = response.headers;
  client.close();
  return resHeaders[HttpHeaders.etagHeader]
      ?.replaceAll('"', '')
      .hashCode
      .toString();
}

void deleteFile(File file) {
  try {
    file.deleteSync(recursive: true);
  } on PathAccessException catch (e) {
    throw UpdatiumError(
      t('fileDeletionError', args: [e.path ?? 'unknown'.t()]),
    );
  }
}

String generateUniqueFileName(String baseName, String ext, String destDir) {
  String fileName = '$baseName.$ext';
  int counter = 1;
  while (File('$destDir/$fileName').existsSync()) {
    fileName = '$baseName($counter).$ext';
    counter++;
  }
  return fileName;
}

Future<String?> promptForFileName(
  BuildContext context,
  String suggestedName,
) async {
  final controller = TextEditingController(text: suggestedName);
  return showDialog<String>(
    context: context,
    builder: (BuildContext context) {
      return AlertDialog(
        title: Text('fileExists'.t()),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('fileExistsPrompt'.t()),
            const SizedBox(height: 16),
            TextField(
              controller: controller,
              decoration: InputDecoration(labelText: 'fileName'.t()),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, null),
            child: Text('cancel'.t()),
          ),
          M3EButton(
            style: M3EButtonStyle.filled,
            onPressed: () => Navigator.pop(context, controller.text),
            child: Text('download'.t()),
          ).withMaterialUiTheme(context),
        ],
      );
    },
  ).then((result) {
    controller.dispose();
    return result;
  });
}

Future<File> downloadFile(
  String url,
  String fileName,
  bool fileNameHasExt,
  Function? onProgress,
  String destDir, {
  bool useExisting = true,
  Map<String, String>? headers,
  bool allowInsecure = false,
  LogsProvider? logs,
  String? preFetchedExt,
}) async {
  // Send the initial request but cancel it as soon as you have the headers
  var reqHeaders = headers ?? {};
  var req = http.Request('GET', Uri.parse(url));
  req.headers.addAll(reqHeaders);
  var headersClient = IOClient(createHttpClient(allowInsecure));
  http.StreamedResponse headersResponse;
  Map<String, String> resHeaders;

  try {
    headersResponse = await headersClient.send(req);
    resHeaders = headersResponse.headers;
  } finally {
    headersClient.close();
  }

  // Use the headers to decide what the file extension is, and
  // whether it supports partial downloads (range request), and
  // what the total size of the file is (if provided)
  String ext;
  if (preFetchedExt != null) {
    ext = preFetchedExt;
  } else {
    // Parse file extension from content-disposition header
    ext = 'apk'; // default
    String? contentDisposition = resHeaders['content-disposition'];
    if (contentDisposition != null) {
      // Extract filename from content-disposition
      RegExp filenameRegex = RegExp(r'filename\s*=\s*"?([^";]+)"?');
      Match? match = filenameRegex.firstMatch(contentDisposition);
      if (match != null) {
        String filename = match.group(1) ?? '';
        // Get extension from filename
        int lastDotIndex = filename.lastIndexOf('.');
        if (lastDotIndex > 0 && lastDotIndex < filename.length - 1) {
          ext = filename.substring(lastDotIndex + 1);
        }
      } else {
        // Fallback to simple split if regex fails
        ext = contentDisposition.split('.').last;
        if (ext.endsWith('"') || ext.endsWith("other")) {
          ext = ext.substring(0, ext.length - 1);
        }
      }
    }

    // Normalize extension
    if ((source_provider.hasSupportedApkExtension(
              Uri.tryParse(url)?.path ?? url,
            ) ||
            ext == 'attachment') &&
        ext != 'apk') {
      ext = 'apk';
    }
  }
  fileName = fileNameHasExt
      ? fileName
      : fileName.split('/').last; // Ensure the fileName is a file name
  File downloadedFile = File('$destDir/$fileName.$ext');
  if (fileNameHasExt) {
    // If the user says the filename already has an ext, ignore whatever you inferred from above
    downloadedFile = File('$destDir/$fileName');
  }

  bool rangeFeatureEnabled = false;
  if (resHeaders['accept-ranges']?.isNotEmpty == true) {
    rangeFeatureEnabled =
        resHeaders['accept-ranges']?.trim().toLowerCase() == 'bytes';
  }
  headersClient.close();

  // If you have an existing file that is usable,
  // decide whether you can use it (either return full or resume partial)
  var fullContentLength = headersResponse.contentLength;
  if (useExisting && downloadedFile.existsSync()) {
    var length = downloadedFile.lengthSync();
    if (fullContentLength == null || !rangeFeatureEnabled) {
      // If there is no content length reported, assume it the existing file is fully downloaded
      // Also if the range feature is not supported, don't trust the content length if any (#1542)
      return downloadedFile;
    } else {
      // Check if resume needed/possible
      if (length == fullContentLength) {
        return downloadedFile;
      }
      if (length > fullContentLength) {
        useExisting = false;
      }
    }
  }

  // Download to a '.temp' file (to distinguish btn. complete/incomplete files)
  File tempDownloadedFile = File('${downloadedFile.path}.part');

  // If there is already a temp file, a download may already be in progress - account for this (see #2073)
  bool tempFileExists = tempDownloadedFile.existsSync();
  if (tempFileExists && useExisting) {
    logs?.add(
      'Partial download exists - will wait: ${tempDownloadedFile.uri.pathSegments.last}',
    );
    bool isDownloading = true;
    int currentTempFileSize = await tempDownloadedFile.length();
    bool shouldReturn = false;
    while (isDownloading) {
      await Future.delayed(Duration(seconds: 7));
      if (tempDownloadedFile.existsSync()) {
        int newTempFileSize = await tempDownloadedFile.length();
        if (newTempFileSize > currentTempFileSize) {
          currentTempFileSize = newTempFileSize;
          logs?.add(
            'Existing partial download still in progress: ${tempDownloadedFile.uri.pathSegments.last}',
          );
        } else {
          logs?.add(
            'Ignoring existing partial download: ${tempDownloadedFile.uri.pathSegments.last}',
          );
          break;
        }
      } else {
        shouldReturn = downloadedFile.existsSync();
      }
    }
    if (shouldReturn) {
      logs?.add(
        'Existing partial download completed - not repeating: ${tempDownloadedFile.uri.pathSegments.last}',
      );
      return downloadedFile;
    } else {
      logs?.add(
        'Existing partial download not in progress: ${tempDownloadedFile.uri.pathSegments.last}',
      );
    }
  }

  // If the range feature is not available (or you need to start a ranged req from 0),
  // complete the already-started request, else cancel it and start a ranged request,
  // and open the file for writing in the appropriate mode
  var targetFileLength = useExisting && tempDownloadedFile.existsSync()
      ? tempDownloadedFile.lengthSync()
      : null;
  int rangeStart = targetFileLength ?? 0;
  IOSink? sink;
  req = http.Request('GET', Uri.parse(url));
  req.headers.addAll(reqHeaders);
  if (rangeFeatureEnabled && fullContentLength != null && rangeStart > 0) {
    reqHeaders.addAll({'range': 'bytes=$rangeStart-${fullContentLength - 1}'});
    sink = tempDownloadedFile.openWrite(mode: FileMode.writeOnlyAppend);
  } else if (tempDownloadedFile.existsSync()) {
    deleteFile(tempDownloadedFile);
  }
  var responseWithClient = await sourceRequestStreamResponse(
    'GET',
    url,
    reqHeaders,
    {},
  );
  HttpClient responseClient = responseWithClient.value.key;
  HttpClientResponse response = responseWithClient.value.value;
  sink ??= tempDownloadedFile.openWrite(mode: FileMode.writeOnly);

  // Perform the download
  var received = 0;
  double? progress;
  DateTime? lastProgressUpdate; // Track last progress update time
  if (rangeStart > 0 && fullContentLength != null) {
    received = rangeStart;
  }
  const downloadUIUpdateInterval = Duration(milliseconds: 500);
  const downloadBufferSize = 32 * 1024; // 32KB
  final downloadBuffer = BytesBuilder();
  await response
      .asBroadcastStream()
      .map((chunk) {
        received += chunk.length;
        final now = DateTime.now();
        if (onProgress != null &&
            (lastProgressUpdate == null ||
                now.difference(lastProgressUpdate!) >=
                    downloadUIUpdateInterval)) {
          progress = fullContentLength != null
              ? clampDouble((received / fullContentLength) * 100, 0, 100)
              : 30;
          onProgress(progress);
          lastProgressUpdate = now;
        }
        return chunk;
      })
      .transform(
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleData: (List<int> data, EventSink<List<int>> s) {
            downloadBuffer.add(data);
            if (downloadBuffer.length >= downloadBufferSize) {
              s.add(downloadBuffer.takeBytes());
            }
          },
          handleDone: (EventSink<List<int>> s) {
            if (downloadBuffer.isNotEmpty) {
              s.add(downloadBuffer.takeBytes());
            }
            s.close();
          },
        ),
      )
      .pipe(sink);
  await sink.close();
  progress = null;
  if (onProgress != null) {
    onProgress(progress);
  }
  if (response.statusCode < 200 || response.statusCode > 299) {
    deleteFile(tempDownloadedFile);
    throw response.reasonPhrase;
  }
  if (tempDownloadedFile.existsSync()) {
    tempDownloadedFile.renameSync(downloadedFile.path);
  }
  responseClient.close();
  return downloadedFile;
}

Future<List<PackageInfo>> getAllInstalledInfo() async {
  return await pm.getInstalledPackages(flags: packageInfoFlags) ?? [];
}

Future<PackageInfo?> getInstalledInfo(
  String? packageName, {
  bool printErr = true,
}) async {
  if (packageName != null) {
    try {
      return await pm.getPackageInfo(
        packageName: packageName,
        flags: packageInfoFlags,
      );
    } catch (e) {
      if (printErr) {
        debugPrint(e.toString());
      }
    }
  }
  return null;
}

Future<Directory> getAppStorageDir() async {
  if (Platform.isAndroid) {
    final externalStorageDirectory = await getExternalStorageDirectory();
    if (externalStorageDirectory != null) return externalStorageDirectory;
  }
  return getApplicationDocumentsDirectory();
}

class AppsProvider with ChangeNotifier {
  // In memory App state (should always be kept in sync with local storage versions)
  Map<String, AppInMemory> apps = {};
  bool loadingApps = false;
  bool gettingUpdates = false;
  bool exportInProgress = false;
  LogsProvider logs = LogsProvider();

  // Tracks app IDs for which the user has requested download cancellation
  final Set<String> _cancelledDownloads = {};

  /// Exposed only for testing — do not use in production code.
  @visibleForTesting
  Set<String> get cancelledDownloadsForTest => _cancelledDownloads;

  // Variables to keep track of the app foreground status (installs can't run in the background)
  bool isForeground = true;
  late Stream<FGBGType>? foregroundStream;
  late StreamSubscription<FGBGType>? foregroundSubscription;
  late Directory APKDir;
  late SettingsProvider settingsProvider = SettingsProvider();

  Iterable<AppInMemory> getAppValues() => apps.values;

  /// Constructor for unit tests only: skips FGBG subscription, settings
  /// initialization, and app loading, all of which require platform
  /// channels unavailable outside a real app context.
  @visibleForTesting
  AppsProvider.forTesting() {
    foregroundStream = null;
    foregroundSubscription = null;
  }

  /// Signals that the download for [appId] should be aborted.
  /// The download loop checks this flag via the progress callback and throws
  /// a [DownloadCancelledError] when it detects the flag, which causes the
  /// partial file to be cleaned up automatically.
  ///
  /// Deliberately does NOT clear downloadProgress here: the actual download
  /// (and its file I/O) keeps running until the next progress tick observes
  /// the flag and throws, which is handled in downloadApp()'s `finally`
  /// block. Clearing downloadProgress early would make areDownloadsRunning()
  /// report false while a download/write is still active, letting a new
  /// download start and race the old one on the same partial file.
  void cancelDownload(String appId) {
    _cancelledDownloads.add(appId);
    if (apps[appId] != null) {
      apps[appId]!.isCancelling = true;
      notifyListeners();
    }
  }

  AppsProvider({bool isBg = false}) {
    // Subscribe to changes in the app foreground status
    foregroundStream = FGBGEvents.instance.stream.asBroadcastStream();
    foregroundSubscription = foregroundStream?.listen((event) async {
      isForeground = event == FGBGType.foreground;
      if (isForeground) {
        await loadApps();
      }
    });
    () async {
      try {
        await settingsProvider.initializeSettings();
        APKDir = Directory('${(await getAppStorageDir()).path}/apks');
        if (!APKDir.existsSync()) {
          APKDir.createSync();
        }
        // Clean up old external cache directory to reduce cache usage
        var cacheDirs = await getExternalCacheDirectories();
        if (cacheDirs?.isNotEmpty ?? false) {
          var oldCacheDir = cacheDirs!.first;
          if (oldCacheDir.existsSync()) {
            try {
              oldCacheDir.deleteSync(recursive: true);
            } catch (e) {
              // Ignore deletion errors
            }
          }
        }
        if (!isBg) {
          // Load Apps into memory (in background processes, this is done later instead of in the constructor)
          await loadApps();
          // Delete any partial APKs (if safe to do so)
          var cutoff = DateTime.now().subtract(const Duration(days: 7));
          APKDir.listSync()
              .where((element) => element.statSync().modified.isBefore(cutoff))
              .forEach((partialApk) {
                if (!areDownloadsRunning()) {
                  partialApk.delete(recursive: true);
                }
              });
        }
      } catch (e) {
        debugPrint('Error during AppsProvider initialization: $e');
      }
    }();
  }

  Future<File> handleAPKIDChange(
    App app,
    PackageInfo newInfo,
    File downloadedFile,
    String downloadUrl,
  ) async {
    // If the APK package ID is different from the App ID, it is either new (using a placeholder ID) or the ID has changed
    // The former case should be handled (give the App its real ID), the latter is a security issue
    var isTempIdBool = isTempId(app);
    if (app.id != newInfo.packageName) {
      if (apps[app.id] != null && !isTempIdBool && !app.allowIdChange) {
        throw IDChangedError(newInfo.packageName!);
      }
      var idChangeWasAllowed = app.allowIdChange;
      app.allowIdChange = false;
      var originalAppId = app.id;
      app.id = newInfo.packageName!;
      downloadedFile = downloadedFile.renameSync(
        '${downloadedFile.parent.path}/${app.id}-${downloadUrl.hashCode}.${downloadedFile.path.split('.').last}',
      );
      if (apps[originalAppId] != null) {
        await removeApps([originalAppId]);
        await saveApps([
          app,
        ], onlyIfExists: !isTempIdBool && !idChangeWasAllowed);
      }
    }
    return downloadedFile;
  }

  Future<void> updatePendingRepoRename(String appId, String? newUrl) async {
    if (apps.containsKey(appId)) {
      apps[appId]!.app.pendingRepoRenameUrl = newUrl;
      await saveApps([apps[appId]!.app]);
    }
  }

  Future<void> acceptRepoRename(String appId, String newUrl) async {
    if (apps.containsKey(appId)) {
      apps[appId]!.app.url = newUrl;
      apps[appId]!.app.pendingRepoRenameUrl = null;
      await saveApps([apps[appId]!.app]);
    }
  }

  Future<Object?> downloadApp(
    App app,
    BuildContext? context, {
    NotificationsProvider? notificationsProvider,
    bool useExisting = true,
  }) async {
    var notifId = DownloadNotification(app.finalName, 0).id;
    if (apps[app.id] != null) {
      apps[app.id]!.downloadProgress = 0;
      notifyListeners();
    }
    try {
      if (app.apkUrls.isEmpty) throw NoAPKError();
      if (app.preferredApkIndex >= app.apkUrls.length) {
        app.preferredApkIndex = app.apkUrls.length - 1;
        // Sync clamped index back to the shared in-memory map so that parallel
        // download coroutines and any refreshBeforeDownload path see the same
        // value rather than a stale, out-of-bounds index.
        apps[app.id]?.app.preferredApkIndex = app.preferredApkIndex;
      }
      if (app.preferredApkIndex < 0) app.preferredApkIndex = 0;
      AppSource source = SourceProvider().getSource(
        app.url,
        overrideSource: app.overrideSource,
      );
      var additionalSettingsPlusSourceConfig = {
        ...app.additionalSettings,
        ...(await source.getSourceConfigValues(
          app.additionalSettings,
          settingsProvider,
        )),
      };
      var downloadUrl = await source.assetUrlPrefetchModifier(
        await source.generalReqPrefetchModifier(
          app.apkUrls[app.preferredApkIndex].value,
          additionalSettingsPlusSourceConfig,
        ),
        app.url,
        additionalSettingsPlusSourceConfig,
      );
      var notif = DownloadNotification(app.finalName, 100);
      notificationsProvider?.cancel(notif.id);
      int? prevProg;
      var fileNameNoExt = '${app.id}-${downloadUrl.hashCode}';
      if (source.urlsAlwaysHaveExtension) {
        fileNameNoExt =
            '$fileNameNoExt.${app.apkUrls[app.preferredApkIndex].key.split('.').last}';
      }
      var headers = await source.getRequestHeaders(
        app.additionalSettings,
        downloadUrl,
        forAPKDownload: true,
      );

      // Determine file extension and check for conflicts
      late String ext;
      if (source.urlsAlwaysHaveExtension) {
        ext = app.apkUrls[app.preferredApkIndex].key.split('.').last;
      } else {
        // Get file extension from headers
        var reqHeaders = headers ?? {};
        var req = http.Request('GET', Uri.parse(downloadUrl));
        req.headers.addAll(reqHeaders);
        var headersClient = IOClient(
          createHttpClient(app.additionalSettings['allowInsecure'] == true),
        );
        http.StreamedResponse headersResponse;
        Map<String, String> resHeaders;
        try {
          headersResponse = await headersClient.send(req);
          resHeaders = headersResponse.headers;
        } finally {
          headersClient.close();
        }

        // Parse file extension from content-disposition header
        ext = 'apk'; // default
        String? contentDisposition = resHeaders['content-disposition'];
        if (contentDisposition != null) {
          // Extract filename from content-disposition
          RegExp filenameRegex = RegExp(r'filename\s*=\s*"?([^";]+)"?');
          Match? match = filenameRegex.firstMatch(contentDisposition);
          if (match != null) {
            String filename = match.group(1) ?? '';
            // Get extension from filename
            int lastDotIndex = filename.lastIndexOf('.');
            if (lastDotIndex > 0 && lastDotIndex < filename.length - 1) {
              ext = filename.substring(lastDotIndex + 1);
            }
          } else {
            // Fallback to simple split if regex fails
            ext = contentDisposition.split('.').last;
            if (ext.endsWith('"') || ext.endsWith("other")) {
              ext = ext.substring(0, ext.length - 1);
            }
          }
        }

        // Normalize extension
        if ((source_provider.hasSupportedApkExtension(
                  Uri.tryParse(downloadUrl)?.path ?? downloadUrl,
                ) ||
                ext == 'attachment') &&
            ext != 'apk') {
          ext = 'apk';
        }
      }

      // Check for existing file and prompt for rename if needed
      String baseFileName = source.urlsAlwaysHaveExtension
          ? fileNameNoExt.substring(0, fileNameNoExt.lastIndexOf('.'))
          : fileNameNoExt;
      String finalFileName = source.urlsAlwaysHaveExtension
          ? fileNameNoExt
          : '$baseFileName.$ext';

      File existingFile = File('${APKDir.path}/$finalFileName');
      if (context != null && existingFile.existsSync() && useExisting) {
        // Check if existing file is the correct version by parsing the APK
        bool isCorrectVersion = false;
        try {
          PackageInfo? existingInfo = await pm.getPackageArchiveInfo(
            archiveFilePath: existingFile.path,
          );
          if (existingInfo != null) {
            // Get the expected version from the app's latest version
            String expectedVersion = app.latestVersion;
            String? existingVersion = existingInfo.versionName;

            // Compare versions using reconcileVersionDifferences for robust comparison
            if (existingVersion != null) {
              var versionMatch = reconcileVersionDifferences(
                expectedVersion,
                existingVersion,
              );
              // If versions share a common format and are equal, or exact match
              isCorrectVersion =
                  (versionMatch?.key == true) ||
                  (existingVersion == expectedVersion);
            }
          }
        } catch (e) {
          // If we can't parse the existing APK, treat it as incorrect version
          isCorrectVersion = false;
        }

        if (!isCorrectVersion) {
          // File exists but is a different version, prompt for rename
          String suggestedName = generateUniqueFileName(
            baseFileName,
            ext,
            APKDir.path,
          );
          if (!context.mounted) {
            return null;
          }
          String? userFileName = await promptForFileName(
            context,
            suggestedName,
          );
          if (userFileName == null) {
            return null;
          }
          // Update fileNameNoExt based on user input
          if (source.urlsAlwaysHaveExtension) {
            fileNameNoExt = userFileName;
          } else {
            fileNameNoExt = userFileName.contains('.')
                ? userFileName.substring(0, userFileName.lastIndexOf('.'))
                : userFileName;
          }
        }
        // If isCorrectVersion is true, we'll use the existing file (downloadFile handles this)
      }

      File? downloadedFile;
      var useExistingForAttempt = useExisting;
      try {
        downloadedFile = await retryAfterDownloadNotFound(
          () => downloadFileWithRetry(
            downloadUrl,
            fileNameNoExt,
            source.urlsAlwaysHaveExtension,
            headers: headers,
            (double? progress) {
              // Abort if the user requested cancellation
              if (_cancelledDownloads.contains(app.id)) {
                _cancelledDownloads.remove(app.id);
                throw DownloadCancelledError();
              }
              int? prog = progress?.ceil();
              if (apps[app.id] != null) {
                apps[app.id]!.downloadProgress = progress;
                notifyListeners();
              }
              notif = DownloadNotification(app.finalName, prog ?? 100);
              if (prog != null && prevProg != prog) {
                notificationsProvider?.notify(notif);
              }
              prevProg = prog;
            },
            APKDir.path,
            useExisting: useExistingForAttempt,
            allowInsecure: app.additionalSettings['allowInsecure'] == true,
            logs: logs,
            preFetchedExt: source.urlsAlwaysHaveExtension ? null : ext,
          ),
          refreshMetadata: () async {
            if (!apps.containsKey(app.id)) {
              throw UpdatiumError('appNotFound'.t());
            }
            await checkUpdate(app.id);
            final refreshed = apps[app.id]!.app;
            if (refreshed.preferredApkIndex >= refreshed.apkUrls.length) {
              refreshed.preferredApkIndex = refreshed.apkUrls.length - 1;
              apps[app.id]!.app.preferredApkIndex = refreshed.preferredApkIndex;
            }
            if (refreshed.preferredApkIndex < 0) {
              refreshed.preferredApkIndex = 0;
            }
            additionalSettingsPlusSourceConfig = {
              ...refreshed.additionalSettings,
              ...(await source.getSourceConfigValues(
                refreshed.additionalSettings,
                settingsProvider,
              )),
            };
            downloadUrl = await source.assetUrlPrefetchModifier(
              await source.generalReqPrefetchModifier(
                refreshed.apkUrls[refreshed.preferredApkIndex].value,
                additionalSettingsPlusSourceConfig,
              ),
              refreshed.url,
              additionalSettingsPlusSourceConfig,
            );
            fileNameNoExt = '${refreshed.id}-${downloadUrl.hashCode}';
            if (source.urlsAlwaysHaveExtension) {
              fileNameNoExt =
                  '$fileNameNoExt.${refreshed.apkUrls[refreshed.preferredApkIndex].key.split('.').last}';
            }
            headers = await source.getRequestHeaders(
              refreshed.additionalSettings,
              downloadUrl,
              forAPKDownload: true,
            );
            useExistingForAttempt = false;
          },
        );
      } catch (e) {
        // Delete partial APK file if download was cancelled or failed
        if (downloadedFile != null && downloadedFile.existsSync()) {
          downloadedFile.deleteSync();
        }
        // Also delete .part file if exists
        var partFile = File(
          '${APKDir.path}/$fileNameNoExt${source.urlsAlwaysHaveExtension ? '' : '.$ext'}.part',
        );
        if (partFile.existsSync()) {
          partFile.deleteSync();
        }
        rethrow;
      }
      // Set to 90 for remaining steps, will make null in 'finally'
      if (apps[app.id] != null) {
        apps[app.id]!.downloadProgress = -1;
        notifyListeners();
        notif = DownloadNotification(app.finalName, -1);
        notificationsProvider?.notify(notif);
      }
      PackageInfo? newInfo;
      var originalAssetName = app.apkUrls[app.preferredApkIndex].key
          .toLowerCase();
      var isAPK = source_provider.endsWithExtension(
        downloadedFile!.path,
        source_provider.supportedApkExtensions[0],
      );
      var isXAPK = source_provider.endsWithExtension(
        downloadedFile.path,
        source_provider.supportedApkExtensions[1],
      );
      var isTarball =
          originalAssetName.endsWith('.tar.gz') ||
          originalAssetName.endsWith('.tgz') ||
          originalAssetName.endsWith('.tar.bz2') ||
          originalAssetName.endsWith('.tar.xz');
      Directory? apkDir;
      if (isAPK) {
        newInfo = await pm.getPackageArchiveInfo(
          archiveFilePath: downloadedFile.path,
        );
      } else {
        // Assume XAPK, ZIP, or tarball
        String apkDirPath = '${downloadedFile.path}-dir';
        if (isTarball) {
          await extractTarballFile(downloadedFile.path, apkDirPath);
        } else {
          await unzipFile(downloadedFile.path, apkDirPath);
        }
        apkDir = Directory(apkDirPath);
        var apks = apkDir
            .listSync(recursive: true)
            .where((e) => source_provider.hasSupportedApkExtension(e.path))
            .whereType<File>()
            .toList();

        // Parse XAPK manifest if present
        var manifest = parseXapkManifest(apkDir);

        // Select appropriate APKs based on device architecture and manifest
        var selectedApks = await selectApksForInstallation(
          apks,
          app.id,
          manifest,
        );

        // Apply custom regex filter if provided
        String? filterRegEx;
        if (isTarball &&
            app.additionalSettings['tarballedApkFilterRegEx']?.isNotEmpty ==
                true) {
          filterRegEx = app.additionalSettings['tarballedApkFilterRegEx'];
        } else if (!isTarball &&
            app.additionalSettings['zippedApkFilterRegEx']?.isNotEmpty ==
                true) {
          filterRegEx = app.additionalSettings['zippedApkFilterRegEx'];
        }
        if (filterRegEx != null) {
          var reg = RegExp(filterRegEx);
          selectedApks.removeWhere((apk) {
            var shouldDelete = !reg.hasMatch(apk.uri.pathSegments.last);
            if (shouldDelete) {
              apk.delete();
            }
            return shouldDelete;
          });
        }

        if (selectedApks.isEmpty) {
          throw NoAPKError();
        }

        // Get package info from the first selected APK
        for (var i = 0; i < selectedApks.length; i++) {
          try {
            newInfo = await pm.getPackageArchiveInfo(
              archiveFilePath: selectedApks[i].path,
            );
            if (newInfo != null) {
              break;
            }
          } catch (e) {
            if (i == selectedApks.length - 1) {
              rethrow;
            }
          }
        }

        // Fallback: if selected APKs failed, try all APKs in the directory
        // This handles cases where app.id is a temp ID and base APK wasn't selected
        if (newInfo == null) {
          for (var i = 0; i < apks.length; i++) {
            try {
              newInfo = await pm.getPackageArchiveInfo(
                archiveFilePath: apks[i].path,
              );
              if (newInfo != null) {
                break;
              }
            } catch (e) {
              if (i == apks.length - 1) {
                rethrow;
              }
            }
          }
        }
      }
      if (newInfo == null) {
        downloadedFile.delete();
        throw UpdatiumError('Could not get ID from APK');
      }
      downloadedFile = await handleAPKIDChange(
        app,
        newInfo,
        downloadedFile,
        downloadUrl,
      );
      // Delete older versions of the file if any
      for (var file in downloadedFile.parent.listSync()) {
        var fn = file.path.split('/').last;
        if (fn.startsWith('${app.id}-') &&
            FileSystemEntity.isFileSync(file.path) &&
            file.path != downloadedFile.path) {
          file.delete(recursive: true);
        }
      }
      if (isAPK) {
        return DownloadedApk(app.id, downloadedFile);
      } else {
        DownloadedDirType dirType;
        if (isXAPK) {
          dirType = DownloadedDirType.XAPK;
        } else if (isTarball) {
          dirType = DownloadedDirType.TARBALL;
        } else {
          dirType = DownloadedDirType.ZIP;
        }
        return DownloadedDir(app.id, downloadedFile, apkDir!, dirType);
      }
    } finally {
      notificationsProvider?.cancel(notifId);
      if (apps[app.id] != null) {
        apps[app.id]!.downloadProgress = null;
        apps[app.id]!.isCancelling = false;
        notifyListeners();
      }
    }
  }

  bool areDownloadsRunning() => apps.values
      .where((element) => element.downloadProgress != null)
      .isNotEmpty;

  Future<bool> canInstallSilently(App app) async {
    if (!settingsProvider.enableBackgroundUpdates) {
      return false;
    }
    if (app.additionalSettings['exemptFromBackgroundUpdates'] == true) {
      logs.add('Exempted from BG updates: ${app.id}');
      return false;
    }
    if (app.apkUrls.length > 1) {
      logs.add('Multiple APK URLs: ${app.id}');
      return false; // Manual API selection means silent install is not possible
    }

    var osInfo = await DeviceInfoPlugin().androidInfo;
    String? installerPackageName;
    try {
      installerPackageName = osInfo.version.sdkInt >= 30
          ? (await pm.getInstallSourceInfo(packageName: app.id))
                ?.installingPackageName
          : (await pm.getInstallerPackageName(packageName: app.id));
    } catch (e) {
      logs.add(
        'Failed to get installed package details: ${app.id} (${e.toString()})',
      );
      return false; // App probably not installed
    }

    int? targetSDK = (await getInstalledInfo(app.id))
        ?.applicationInfo
        ?.targetSdkVersion;
    int requiredSDK = osInfo.version.sdkInt - 3;
    // The APK should target a new enough API
    // https://developer.android.com/reference/android/content/pm/PackageInstaller.SessionParams#setRequireUserAction(int)
    if (!(targetSDK != null && targetSDK >= requiredSDK)) {
      logs.add(
        'App currently targets API $targetSDK which is too low for background updates (requires API $requiredSDK): ${app.id}',
      );
      return false;
    }

    if (settingsProvider.useShizuku) {
      return true;
    }

    if (app.id == updatiumId) {
      return false;
    }
    if (installerPackageName != updatiumId) {
      // If we did not install the app, silent install is not possible
      return false;
    }
    if (osInfo.version.sdkInt < 36) {
      // The OS must also be new enough
      logs.add('Android SDK too old: ${osInfo.version.sdkInt}');
      return false;
    }
    return true;
  }

  Future<void> waitForUserToReturnToForeground(BuildContext context) async {
    NotificationsProvider notificationsProvider = context
        .read<NotificationsProvider>();
    if (!isForeground) {
      await notificationsProvider.notify(
        completeInstallationNotification,
        cancelExisting: true,
      );
      while (await FGBGEvents.instance.stream.first != FGBGType.foreground) {}
      await notificationsProvider.cancel(completeInstallationNotification.id);
    }
  }

  Future<bool> canDowngradeApps() async =>
      (await getInstalledInfo('com.berdik.letmedowngrade')) != null;

  Future<void> unzipFile(String filePath, String destinationPath) async {
    await ZipFile.extractToDirectory(
      zipFile: File(filePath),
      destinationDir: Directory(destinationPath),
    );
  }

  Future<void> extractTarballFile(
    String filePath,
    String destinationPath,
  ) async {
    final bytes = await File(filePath).readAsBytes();
    List<int> decompressed;

    // Detect compression by magic bytes (file extension may be wrong after download)
    if (bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b) {
      // gzip
      decompressed = archive.GZipDecoder().decodeBytes(bytes);
    } else if (bytes.length >= 3 &&
        bytes[0] == 0x42 &&
        bytes[1] == 0x5a &&
        bytes[2] == 0x68) {
      // bzip2 ('BZh')
      decompressed = archive.BZip2Decoder().decodeBytes(bytes);
    } else if (bytes.length >= 6 &&
        bytes[0] == 0xfd &&
        bytes[1] == 0x37 &&
        bytes[2] == 0x7a &&
        bytes[3] == 0x58 &&
        bytes[4] == 0x5a &&
        bytes[5] == 0x00) {
      // xz
      decompressed = archive.XZDecoder().decodeBytes(bytes);
    } else {
      // Assume uncompressed tar
      decompressed = bytes;
    }

    final tarArchive = archive.TarDecoder().decodeBytes(decompressed);
    final destDir = Directory(destinationPath);
    if (!destDir.existsSync()) {
      destDir.createSync(recursive: true);
    }
    // Resolve the canonical destination path once, to check every entry against.
    final destCanonical = path.canonicalize(destDir.absolute.path);
    for (final file in tarArchive.files) {
      // Reject symlinks/hardlinks outright - never follow or materialize them,
      // since a link target is an independent traversal vector on top of the
      // entry name itself.
      if (file.isSymbolicLink) {
        logs.add(
          'Rejected tarball entry (symlink, not supported): ${file.name}',
        );
        continue;
      }
      if (!file.isFile) {
        continue;
      }

      // Reject absolute paths and drive-letter paths outright - a legitimate
      // archive entry should always be relative.
      if (path.isAbsolute(file.name) ||
          RegExp(r'^[A-Za-z]:').hasMatch(file.name)) {
        logs.add('Rejected tarball entry (absolute/drive path): ${file.name}');
        continue;
      }

      // Join and normalize, then re-verify the resolved path is still inside
      // destDir. normalize() alone only collapses '..' segments syntactically;
      // it does not guarantee the result stays within destDir, so the
      // isWithin check (against the canonicalized paths) is the real guard.
      final joinedPath = path.join(destDir.path, file.name);
      final outCanonical = path.canonicalize(path.normalize(joinedPath));
      if (!path.isWithin(destCanonical, outCanonical) &&
          outCanonical != destCanonical) {
        logs.add(
          'Rejected tarball entry (path traversal attempt): ${file.name}',
        );
        continue;
      }

      final outFile = File(outCanonical);
      await outFile.create(recursive: true);
      await outFile.writeAsBytes(file.content as List<int>);
    }
  }

  // Parse XAPK manifest.json if present
  Map<String, dynamic>? parseXapkManifest(Directory extractedDir) {
    try {
      var manifestFile = File('${extractedDir.path}/manifest.json');
      if (manifestFile.existsSync()) {
        var manifestContent = manifestFile.readAsStringSync();
        var manifest = jsonDecode(manifestContent) as Map<String, dynamic>;

        // Validate manifest structure
        if (manifest.containsKey('split_apks')) {
          // Ensure split_apks is a list
          if (manifest['split_apks'] is! List) {
            logs.add('Invalid XAPK manifest: split_apks is not a list');
            return null;
          }
        }

        return manifest;
      }
    } catch (e) {
      logs.add('Failed to parse XAPK manifest: ${e.toString()}');
    }
    return null;
  }

  // Get device supported ABIs in order of preference
  Future<List<String>> getDeviceAbis() async {
    var androidInfo = await DeviceInfoPlugin().androidInfo;
    return androidInfo.supportedAbis;
  }

  // Get device display density bucket (e.g., mdpi, hdpi, xhdpi, xxhdpi, xxxhdpi)
  String getDeviceDensityBucket() {
    // Get device pixel ratio from Flutter
    final views = WidgetsBinding.instance.platformDispatcher.views;
    final pixelRatio = views.isNotEmpty ? views.first.devicePixelRatio : 2.0;

    // Map pixel ratio to density buckets
    if (pixelRatio < 1.0) return 'ldpi';
    if (pixelRatio < 1.5) return 'mdpi';
    if (pixelRatio < 2.0) return 'hdpi';
    if (pixelRatio < 3.0) return 'xhdpi';
    if (pixelRatio < 4.0) return 'xxhdpi';
    return 'xxxhdpi';
  }

  // Filter APKs based on device architecture
  Future<List<File>> filterApksByArchitecture(List<File> apkFiles) async {
    if (apkFiles.isEmpty) return apkFiles;

    var deviceAbis = await getDeviceAbis();
    List<File> filteredApks = [];

    // Try to match APKs with device ABI in order of preference
    for (var abi in deviceAbis) {
      // More precise matching: look for ABI as a separate component in filename
      // Matches patterns like: arm64-v8a, _arm64-v8a, -arm64-v8a, arm64-v8a.apk
      var suffix = '';
      if (abi.toLowerCase() == 'x86') {
        suffix = r'(?!_?64)';
      } else if (abi.toLowerCase() == 'armeabi') {
        suffix = r'(?!-?v7a)';
      }
      var abiPattern = RegExp(
        r'[-_\.]?' + RegExp.escape(abi.toLowerCase()) + suffix + r'[-_\.]',
      );
      var matchingApks = apkFiles.where((file) {
        var fileName = file.uri.pathSegments.last.toLowerCase();
        return abiPattern.hasMatch(fileName);
      }).toList();

      if (matchingApks.isNotEmpty) {
        filteredApks.addAll(matchingApks);
        break; // Use the first matching ABI
      }
    }

    // If no architecture-specific APKs found, return all APKs
    if (filteredApks.isEmpty) {
      return apkFiles;
    }

    // Apply density filtering if multiple APKs remain (for bundled APKs)
    if (filteredApks.length > 1) {
      filteredApks = await _filterByDensity(filteredApks);
    }

    return filteredApks;
  }

  // Filter APKs by device display density (for bundled APKs with density splits)
  Future<List<File>> _filterByDensity(List<File> apkFiles) async {
    var deviceDensity = getDeviceDensityBucket();

    // Density buckets in order of preference (fallback to lower density if exact match not found)
    var densityBuckets = [
      'xxxhdpi',
      'xxhdpi',
      'xhdpi',
      'hdpi',
      'mdpi',
      'ldpi',
      'nodpi',
    ];
    var deviceIndex = densityBuckets.indexOf(deviceDensity);

    // Try to find APKs matching device density or lower
    for (var i = deviceIndex; i < densityBuckets.length; i++) {
      var density = densityBuckets[i];
      var densityPattern = RegExp(r'[-_\.]?' + density + r'[-_\.]');
      var matchingApks = apkFiles.where((file) {
        var fileName = file.uri.pathSegments.last.toLowerCase();
        return densityPattern.hasMatch(fileName);
      }).toList();

      if (matchingApks.isNotEmpty) {
        return matchingApks;
      }
    }

    // If no density-specific APKs found, return all APKs
    return apkFiles;
  }

  // Select appropriate APKs for installation from XAPK
  Future<List<File>> selectApksForInstallation(
    List<File> apkFiles,
    String appId,
    Map<String, dynamic>? manifest,
  ) async {
    if (apkFiles.isEmpty) {
      return apkFiles;
    }

    // Prioritize APKs that start with app ID
    File? baseApk;
    List<File> otherApks = [];

    for (var apk in apkFiles) {
      var fileName = apk.uri.pathSegments.last;
      if (fileName.startsWith(appId)) {
        baseApk = apk;
      } else {
        otherApks.add(apk);
      }
    }

    // If manifest exists, use it for intelligent selection
    if (manifest != null && manifest.containsKey('split_apks')) {
      var splitApks = manifest['split_apks'] as List;

      // Build a map of APK files by their names for quick lookup
      var apkMap = <String, File>{};
      for (var apk in apkFiles) {
        apkMap[apk.uri.pathSegments.last] = apk;
      }

      // Select splits based on manifest and device capabilities
      List<File> selectedApks = [];

      // Always include base APK if found
      if (baseApk != null) {
        selectedApks.add(baseApk);
      }

      // Select architecture-specific splits
      var deviceAbis = await getDeviceAbis();
      var deviceDensity = getDeviceDensityBucket();

      int matchedSplits = 0;
      int missingSplits = 0;

      for (var split in splitApks) {
        if (split is Map<String, dynamic>) {
          var splitFile = split['file'] as String?;
          var splitAbi = split['abi'] as String?;
          var splitDensity = split['density'] as String?;

          if (splitFile != null) {
            if (apkMap.containsKey(splitFile)) {
              var apk = apkMap[splitFile]!;

              // Check if this split matches device capabilities
              bool matchesAbi =
                  splitAbi == null || deviceAbis.contains(splitAbi);
              bool matchesDensity =
                  splitDensity == null ||
                  splitDensity == deviceDensity ||
                  splitDensity == 'nodpi';

              if (matchesAbi && matchesDensity) {
                if (!selectedApks.contains(apk)) {
                  selectedApks.add(apk);
                  matchedSplits++;
                }
              }
            } else {
              missingSplits++;
            }
          }
        }
      }

      // Log warnings for incomplete bundles
      if (missingSplits > 0) {
        logs.add(
          'Warning: XAPK bundle is incomplete - $missingSplits split(s) referenced in manifest are missing',
        );
      }

      // If manifest-based selection failed or returned too few APKs, fallback to filename-based filtering
      if (selectedApks.length < 2) {
        logs.add(
          'Manifest-based selection returned insufficient APKs, falling back to filename-based filtering',
        );
        var filteredApks = await filterApksByArchitecture(
          baseApk != null ? [baseApk, ...otherApks] : otherApks,
        );

        // If base APK was found, ensure it's first
        if (baseApk != null && filteredApks.contains(baseApk)) {
          filteredApks.remove(baseApk);
          filteredApks.insert(0, baseApk);
        }

        return filteredApks;
      }

      logs.add(
        'Selected $matchedSplits split APK(s) from manifest for device ABI $deviceAbis and density $deviceDensity',
      );
      return selectedApks;
    }

    // Fallback: use architecture filtering without manifest
    var allApks = baseApk != null ? [baseApk, ...otherApks] : otherApks;
    var filteredApks = await filterApksByArchitecture(allApks);

    // Ensure base APK (if found) is first
    if (baseApk != null && filteredApks.contains(baseApk)) {
      filteredApks.remove(baseApk);
      filteredApks.insert(0, baseApk);
    }

    return filteredApks;
  }

  Future<bool> installApkDir(
    DownloadedDir dir,
    BuildContext? firstTimeWithContext, {
    bool shizukuPretendToBeGooglePlay = false,
    bool forceDelete = false,
  }) async {
    var somethingInstalled = false;
    try {
      MultiAppMultiError errors = MultiAppMultiError();
      List<File> APKFiles = [];
      for (var file
          in dir.extracted
              .listSync(recursive: true, followLinks: false)
              .whereType<File>()) {
        if (source_provider.hasSupportedApkExtension(file.path)) {
          APKFiles.add(file);
        } else if (file.path.toLowerCase().endsWith('.obb')) {
          await moveObbFile(file, dir.appId);
        }
      }

      if (APKFiles.isEmpty) {
        throw NoAPKError();
      }

      // Parse XAPK manifest if present
      var manifest = parseXapkManifest(dir.extracted);

      // Select appropriate APKs based on device architecture and manifest
      var selectedApks = await selectApksForInstallation(
        APKFiles,
        dir.appId,
        manifest,
      );

      if (selectedApks.isEmpty) {
        throw NoAPKError();
      }

      logs.add(
        'Installing ${selectedApks.length} APK(s) from ${dir.type} (filtered from ${APKFiles.length} total)',
      );

      try {
        // ignore: use_build_context_synchronously
        var wasInstalled = await installApk(
          DownloadedApk(dir.appId, selectedApks[0]),
          firstTimeWithContext,
          shizukuPretendToBeGooglePlay: shizukuPretendToBeGooglePlay,
          additionalAPKs: selectedApks.length > 1
              ? selectedApks
                    .sublist(1)
                    .map((a) => DownloadedApk(dir.appId, a))
                    .toList()
              : [],
          forceDelete: forceDelete,
        );
        somethingInstalled = somethingInstalled || wasInstalled;
        if (forceDelete) {
          dir.file.delete(recursive: true);
        }
      } catch (e) {
        logs.add('Could not install APKs from ${dir.type}: ${e.toString()}');
        errors.add(dir.appId, e, appName: apps[dir.appId]?.name);
      }
      if (errors.idsByErrorString.isNotEmpty) {
        throw errors;
      }
    } finally {
      dir.extracted.delete(recursive: true);
    }
    return somethingInstalled;
  }

  Future<bool> installApk(
    DownloadedApk file,
    BuildContext? firstTimeWithContext, {
    bool shizukuPretendToBeGooglePlay = false,
    List<DownloadedApk> additionalAPKs = const [],
    bool forceDelete = false,
  }) async {
    if (firstTimeWithContext != null &&
        settingsProvider.beforeNewInstallsShareToAppVerifierBG &&
        (await getInstalledInfo('com.roundsalmon4.appverifier')) != null) {
      XFile f = XFile.fromData(
        file.file.readAsBytesSync(),
        mimeType: 'application/vnd.android.package-archive',
      );
      Fluttertoast.showToast(
        msg: 'appVerifierInstructionToast'.t(),
        toastLength: Toast.LENGTH_LONG,
      );
      await SharePlus.instance.share(ShareParams(files: [f]));
    }
    var newInfo = await pm.getPackageArchiveInfo(
      archiveFilePath: file.file.path,
    );
    if (newInfo == null) {
      try {
        deleteFile(file.file);
        for (var a in additionalAPKs) {
          deleteFile(a.file);
        }
      } catch (e) {
        //
      } finally {
        throw UpdatiumError('badDownload'.t());
      }
    }
    // Guard against the app being absent from the in-memory map.
    // This can happen when handleAPKIDChange resolves a temp/placeholder ID to
    // the real package name but the original entry was never in `apps` (e.g. the
    // add flow added the app after the download started), causing a null-bang crash.
    if (apps[file.appId] == null) {
      throw UpdatiumError('appNotFound'.t());
    }
    PackageInfo? appInfo = await getInstalledInfo(apps[file.appId]!.app.id);
    logs.add(
      'Installing "${newInfo.packageName}" version "${newInfo.versionName}" versionCode "${newInfo.versionCode}"${appInfo != null ? ' (from existing version "${appInfo.versionName}" versionCode "${appInfo.versionCode}")' : ''}',
    );
    if (appInfo != null &&
        newInfo.versionCode! < appInfo.versionCode! &&
        !(await canDowngradeApps())) {
      throw DowngradeError(appInfo.versionCode!, newInfo.versionCode!);
    }
    int? code;
    if (!settingsProvider.useShizuku) {
      var allAPKs = [file.file.path];
      allAPKs.addAll(additionalAPKs.map((a) => a.file.path));
      code = await AndroidPackageInstaller.installApk(
        apkFilePath: allAPKs.join(','),
      );
    } else {
      code = await ShizukuApkInstaller().installAPK(
        file.file.uri.toString(),
        shizukuPretendToBeGooglePlay ? "com.android.vending" : "",
      );
    }
    bool installed = false;
    if (code != null && code != 0 && code != 3) {
      try {
        deleteFile(file.file);
      } catch (e) {
        //
      } finally {
        throw InstallError(code);
      }
    } else if (code == 0) {
      installed = true;
      apps[file.appId]!.app.installedVersion =
          apps[file.appId]!.app.latestVersion;
      if (forceDelete) {
        file.file.delete(recursive: true);
      }
    }
    await saveApps([apps[file.appId]!.app]);
    return installed;
  }

  Future<String> getStorageRootPath() async {
    return '/${(await getAppStorageDir()).uri.pathSegments.sublist(0, 3).join('/')}';
  }

  Future<void> moveObbFile(File file, String appId) async {
    if (!file.path.toLowerCase().endsWith('.obb')) return;

    int sdkInt = (await DeviceInfoPlugin().androidInfo).version.sdkInt;
    if (sdkInt <= 29) {
      await Permission.storage.request();
    } else {
      var status = await Permission.manageExternalStorage.status;
      if (!status.isGranted) {
        status = await Permission.manageExternalStorage.request();
        if (!status.isGranted) {
          throw Exception(
            'MANAGE_EXTERNAL_STORAGE permission denied - cannot access OBB directory',
          );
        }
      }
    }

    String obbDirPath = "${await getStorageRootPath()}/Android/obb/$appId";
    Directory(obbDirPath).createSync(recursive: true);

    String obbFileName = file.path.split("/").last;
    await file.copy("$obbDirPath/$obbFileName");
  }

  void uninstallApp(String appId) async {
    var intent = AndroidIntent(
      action: 'android.intent.action.DELETE',
      data: 'package:$appId',
      flags: <int>[Flag.FLAG_ACTIVITY_NEW_TASK],
      package: 'vnd.android.package-archive',
    );
    await intent.launch();
  }

  Future<MapEntry<String, String>?> confirmAppFileUrl(
    App app,
    BuildContext? context,
    bool pickAnyAsset, {
    bool evenIfSingleChoice = false,
    int? progressIndicatorStep,
    int? progressIndicatorTotal,
  }) async {
    var urlsToSelectFrom = app.apkUrls;
    if (pickAnyAsset) {
      urlsToSelectFrom = [...urlsToSelectFrom, ...app.otherAssetUrls];
    }
    // If the App has more than one APK, the user should pick one (if context provided)
    MapEntry<String, String>? appFileUrl =
        urlsToSelectFrom[app.preferredApkIndex >= 0
            ? app.preferredApkIndex
            : 0];
    // get device supported architecture
    List<String> archs = (await DeviceInfoPlugin().androidInfo).supportedAbis;

    if ((urlsToSelectFrom.length > 1 || evenIfSingleChoice) &&
        context != null) {
      appFileUrl = await showDialog(
        // ignore: use_build_context_synchronously
        context: context,
        builder: (BuildContext ctx) {
          return AppFilePicker(
            app: app,
            initVal: appFileUrl,
            archs: archs,
            pickAnyAsset: pickAnyAsset,
            progressIndicatorStep: progressIndicatorStep,
            progressIndicatorTotal: progressIndicatorTotal,
          );
        },
      );
    }
    getHost(String url) {
      if (url == 'placeholder') {
        return null;
      }
      var temp = Uri.parse(url).host.split('.');
      return temp.sublist(temp.length - 2).join('.');
    }

    // If the picked APK comes from an origin different from the source, get user confirmation (if context provided)
    if (appFileUrl != null &&
        ![
          getHost(app.url),
          'placeholder',
        ].contains(getHost(appFileUrl.value)) &&
        context != null) {
      if (!(settingsProvider.hideAPKOriginWarning) &&
          await showDialog(
                // ignore: use_build_context_synchronously
                context: context,
                builder: (BuildContext ctx) {
                  return APKOriginWarningDialog(
                    sourceUrl: app.url,
                    apkUrl: appFileUrl!.value,
                  );
                },
              ) !=
              true) {
        appFileUrl = null;
      }
    }
    return appFileUrl;
  }

  // Filters app IDs into those that can be installed and those that are track-only,
  // refreshing stale data and confirming file URLs before returning.
  Future<(List<String>, List<String>)> _resolveAppsToInstall(
    List<String> appIds,
    BuildContext? context,
  ) async {
    List<String> appsToInstall = [];
    List<String> trackOnlyAppsToUpdate = [];
    for (var id in appIds) {
      if (apps[id] == null) {
        throw UpdatiumError('appNotFound'.t());
      }
      MapEntry<String, String>? apkUrl;
      var trackOnly = apps[id]!.app.additionalSettings['trackOnly'] == true;
      var refreshBeforeDownload =
          apps[id]!.app.additionalSettings['refreshBeforeDownload'] == true ||
          apps[id]!.app.apkUrls.isNotEmpty &&
              apps[id]!.app.apkUrls.first.value == 'placeholder';
      if (refreshBeforeDownload) {
        await checkUpdate(apps[id]!.app.id);
      }
      if (!trackOnly) {
        if (apps[id]!.app.apkUrls.isEmpty) throw NoAPKError();
        // ignore: use_build_context_synchronously
        apkUrl = await confirmAppFileUrl(apps[id]!.app, context, false);
      }
      if (apkUrl != null) {
        var url = apkUrl.value;
        int urlInd = apps[id]!.app.apkUrls.indexWhere((e) => e.value == url);
        if (urlInd >= 0 && urlInd != apps[id]!.app.preferredApkIndex) {
          apps[id]!.app.preferredApkIndex = urlInd;
          await saveApps([apps[id]!.app]);
        }
        if (context != null || await canInstallSilently(apps[id]!.app)) {
          appsToInstall.add(id);
        }
      }
      if (trackOnly) {
        trackOnlyAppsToUpdate.add(id);
      }
    }
    return (appsToInstall, trackOnlyAppsToUpdate);
  }

  // Given a list of AppIds, uses stored info about the apps to download APKs and install them
  // If the APKs can be installed silently, they are
  // If no BuildContext is provided, apps that require user interaction are ignored
  // If user input is needed and the App is in the background, a notification is sent to get the user's attention
  // Returns an array of Ids for Apps that were successfully downloaded, regardless of installation result
  Future<List<String>> downloadAndInstallLatestApps(
    List<String> appIds,
    BuildContext? context, {
    NotificationsProvider? notificationsProvider,
    bool forceParallelDownloads = false,
    bool useExisting = true,
  }) async {
    notificationsProvider =
        notificationsProvider ?? context?.read<NotificationsProvider>();

    var (appsToInstall, trackOnlyAppsToUpdate) = await _resolveAppsToInstall(
      appIds,
      context,
    );

    // Mark all specified track-only apps as latest
    saveApps(
      trackOnlyAppsToUpdate.map((e) {
        var a = apps[e]!.app;
        a.installedVersion = a.latestVersion;
        return a;
      }).toList(),
    );

    // Prepare to download+install Apps
    MultiAppMultiError errors = MultiAppMultiError();
    List<String> installedIds = [];

    // Move Updatium to the end of the line (let all other apps update first)
    appsToInstall = moveStrToEnd(
      appsToInstall,
      updatiumId,
      strB: updatiumTempId,
    );
    appsToInstall = moveStrToEnd(appsToInstall, '$updatiumId.fdroid');

    Future<void> installFn(
      String id,
      bool willBeSilent,
      DownloadedApk? downloadedFile,
      DownloadedDir? downloadedDir,
    ) async {
      apps[id]?.downloadProgress = -1;
      notifyListeners();
      try {
        bool sayInstalled = true;
        var contextIfNewInstall = apps[id]?.installedInfo == null
            ? context
            : null;
        bool shizukuPretendToBeGooglePlay =
            settingsProvider.shizukuPretendToBeGooglePlay ||
            apps[id]!.app.additionalSettings['shizukuPretendToBeGooglePlay'] ==
                true;
        if (downloadedFile != null) {
          // ignore: use_build_context_synchronously
          sayInstalled = await installApk(
            downloadedFile,
            contextIfNewInstall,
            shizukuPretendToBeGooglePlay: shizukuPretendToBeGooglePlay,
            forceDelete: true,
          );
        } else {
          // ignore: use_build_context_synchronously
          sayInstalled = await installApkDir(
            downloadedDir!,
            contextIfNewInstall,
            shizukuPretendToBeGooglePlay: shizukuPretendToBeGooglePlay,
            forceDelete: true,
          );
        }
        if (willBeSilent && context == null) {
          if (!settingsProvider.useShizuku) {
            notificationsProvider?.notify(
              SilentUpdateAttemptNotification([apps[id]!.app], id: id.hashCode),
            );
          } else {
            notificationsProvider?.notify(
              SilentUpdateNotification(
                [apps[id]!.app],
                sayInstalled,
                id: id.hashCode,
              ),
            );
          }
        }
        if (sayInstalled) {
          installedIds.add(id);
          // Dismiss the update notification since the app was successfully installed
          notificationsProvider?.cancel(UpdateNotification([]).id);
        }
      } finally {
        apps[id]?.downloadProgress = null;
        notifyListeners();
      }
    }

    Future<Map<Object?, Object?>> downloadFn(
      String id, {
      bool skipInstalls = false,
    }) async {
      bool willBeSilent = false;
      DownloadedApk? downloadedFile;
      DownloadedDir? downloadedDir;
      try {
        var downloadedArtifact =
            // ignore: use_build_context_synchronously
            await downloadApp(
              apps[id]!.app,
              context,
              notificationsProvider: notificationsProvider,
              useExisting: useExisting,
            );
        if (downloadedArtifact == null) {
          return {
            'id': id,
            'willBeSilent': false,
            'downloadedFile': null,
            'downloadedDir': null,
            'cancelled': true,
          };
        }
        if (downloadedArtifact is DownloadedApk) {
          downloadedFile = downloadedArtifact;
        } else {
          downloadedDir = downloadedArtifact as DownloadedDir;
        }
        id = downloadedFile?.appId ?? downloadedDir?.appId ?? id;
        willBeSilent = await canInstallSilently(apps[id]!.app);
        if (!settingsProvider.useShizuku) {
          if (!(await settingsProvider.getInstallPermission(enforce: false))) {
            throw UpdatiumError('cancelled'.t());
          }
        } else {
          switch ((await ShizukuApkInstaller().checkPermission())!) {
            case 'services_not_found':
              throw UpdatiumError('shizukuBinderNotFound'.t());
            case 'old_shizuku':
              throw UpdatiumError('shizukuOld'.t());
            case 'old_android_with_adb':
              throw UpdatiumError('shizukuOldAndroidWithADB'.t());
            case 'denied':
              throw UpdatiumError('cancelled'.t());
          }
        }
        if (!willBeSilent && context != null && !settingsProvider.useShizuku) {
          // ignore: use_build_context_synchronously
          await waitForUserToReturnToForeground(context);
        }
      } catch (e) {
        // Silently accept user-initiated cancellations
        if (e is! DownloadCancelledError) {
          errors.add(id, e, appName: apps[id]?.name);
        } else {
          return {
            'id': id,
            'willBeSilent': false,
            'downloadedFile': null,
            'downloadedDir': null,
            'cancelled': true,
          };
        }
      }
      return {
        'id': id,
        'willBeSilent': willBeSilent,
        'downloadedFile': downloadedFile,
        'downloadedDir': downloadedDir,
      };
    }

    List<Map<Object?, Object?>> downloadResults = [];
    if (forceParallelDownloads || !settingsProvider.parallelDownloads) {
      for (var id in appsToInstall) {
        downloadResults.add(await downloadFn(id));
      }
    } else {
      downloadResults = await Future.wait(
        appsToInstall.map((id) => downloadFn(id, skipInstalls: true)),
      );
    }
    for (var res in downloadResults) {
      if (!errors.appIdNames.containsKey(res['id']) &&
          res['cancelled'] != true) {
        try {
          await installFn(
            res['id'] as String,
            res['willBeSilent'] as bool,
            res['downloadedFile'] as DownloadedApk?,
            res['downloadedDir'] as DownloadedDir?,
          );
        } catch (e) {
          var id = res['id'] as String;
          errors.add(id, e, appName: apps[id]?.name);
        }
      }
    }

    if (errors.idsByErrorString.isNotEmpty) {
      throw errors;
    }

    return installedIds;
  }

  Future<List<String>> downloadAppAssets(
    List<String> appIds,
    BuildContext context, {
    bool forceParallelDownloads = false,
  }) async {
    NotificationsProvider notificationsProvider = context
        .read<NotificationsProvider>();
    List<MapEntry<MapEntry<String, String>, App>> filesToDownload = [];
    for (var id in appIds) {
      if (apps[id] == null) {
        throw UpdatiumError('appNotFound'.t());
      }
      MapEntry<String, String>? fileUrl;
      var refreshBeforeDownload =
          apps[id]!.app.additionalSettings['refreshBeforeDownload'] == true ||
          apps[id]!.app.apkUrls.isNotEmpty &&
              apps[id]!.app.apkUrls.first.value == 'placeholder';
      if (refreshBeforeDownload) {
        await checkUpdate(apps[id]!.app.id);
      }
      if (apps[id]!.app.apkUrls.isNotEmpty ||
          apps[id]!.app.otherAssetUrls.isNotEmpty) {
        if (!context.mounted) return [];
        MapEntry<String, String>? tempFileUrl = await confirmAppFileUrl(
          apps[id]!.app,
          context,
          true,
          evenIfSingleChoice: true,
        );
        if (tempFileUrl != null) {
          var s = SourceProvider().getSource(
            apps[id]!.app.url,
            overrideSource: apps[id]!.app.overrideSource,
          );
          var additionalSettingsPlusSourceConfig = {
            ...apps[id]!.app.additionalSettings,
            ...(await s.getSourceConfigValues(
              apps[id]!.app.additionalSettings,
              settingsProvider,
            )),
          };
          fileUrl = MapEntry(
            tempFileUrl.key,
            await s.assetUrlPrefetchModifier(
              await s.generalReqPrefetchModifier(
                tempFileUrl.value,
                additionalSettingsPlusSourceConfig,
              ),
              apps[id]!.app.url,
              additionalSettingsPlusSourceConfig,
            ),
          );
        }
      }
      if (fileUrl != null) {
        filesToDownload.add(MapEntry(fileUrl, apps[id]!.app));
      }
    }

    // Prepare to download+install Apps
    MultiAppMultiError errors = MultiAppMultiError();
    List<String> downloadedIds = [];

    Future<void> downloadFn(MapEntry<String, String> fileUrl, App app) async {
      try {
        String downloadPath = '${await getStorageRootPath()}/Download';
        await downloadFile(
          fileUrl.value,
          fileUrl.key,
          true,
          (double? progress) {
            notificationsProvider.notify(
              DownloadNotification(fileUrl.key, progress?.ceil() ?? 0),
            );
          },
          downloadPath,
          headers: await SourceProvider()
              .getSource(app.url, overrideSource: app.overrideSource)
              .getRequestHeaders(
                app.additionalSettings,
                fileUrl.value,
                forAPKDownload:
                    source_provider.hasSupportedApkExtension(fileUrl.key)
                    ? true
                    : false,
              ),
          useExisting: false,
          allowInsecure: app.additionalSettings['allowInsecure'] == true,
          logs: logs,
        );
        String downloadedFilePath = '$downloadPath/${fileUrl.key}';
        notificationsProvider.notify(
          DownloadedNotification(
            fileUrl.key,
            fileUrl.value,
            downloadedFilePath,
          ),
        );
      } catch (e) {
        errors.add(fileUrl.key, e);
      } finally {
        notificationsProvider.cancel(DownloadNotification(fileUrl.key, 0).id);
      }
    }

    if (forceParallelDownloads || !settingsProvider.parallelDownloads) {
      for (var urlWithApp in filesToDownload) {
        await downloadFn(urlWithApp.key, urlWithApp.value);
      }
    } else {
      await Future.wait(
        filesToDownload.map(
          (urlWithApp) => downloadFn(urlWithApp.key, urlWithApp.value),
        ),
      );
    }
    if (errors.idsByErrorString.isNotEmpty) {
      throw errors;
    }
    return downloadedIds;
  }

  Future<Directory> getAppsDir() async {
    Directory appsDir = Directory(
      '${(await getAppStorageDir()).path}/app_data',
    );
    if (!appsDir.existsSync()) {
      appsDir.createSync();
    }
    return appsDir;
  }

  bool isVersionDetectionPossible(AppInMemory? app) {
    if (app?.app == null) {
      return false;
    }
    var source = SourceProvider().getSource(
      app!.app.url,
      overrideSource: app.app.overrideSource,
    );
    var naiveStandardVersionDetection =
        app.app.additionalSettings['naiveStandardVersionDetection'] == true ||
        source.naiveStandardVersionDetection;
    String? realInstalledVersion =
        app.app.additionalSettings['useVersionCodeAsOSVersion'] == true
        ? app.installedInfo?.versionCode?.toString()
        : app.installedInfo?.versionName;
    bool isHTMLWithNoVersionDetection =
        (source.runtimeType.toString() == 'HTML' &&
        (app.app.additionalSettings['versionExtractionRegEx'] as String?)
                ?.isNotEmpty !=
            true);
    bool isDirectAPKLink = source.runtimeType == DirectAPKLink().runtimeType;
    return app.app.additionalSettings['trackOnly'] != true &&
        app.app.additionalSettings['releaseDateAsVersion'] != true &&
        !isHTMLWithNoVersionDetection &&
        !isDirectAPKLink &&
        realInstalledVersion != null &&
        app.app.installedVersion != null &&
        (reconcileVersionDifferences(
                  realInstalledVersion,
                  app.app.installedVersion!,
                ) !=
                null ||
            naiveStandardVersionDetection);
  }

  // Given an App and it's on-device info...
  // Reconcile unexpected differences between its reported installed version, real installed version, and reported latest version
  App? getCorrectedInstallStatusAppIfPossible(
    App app,
    PackageInfo? installedInfo,
  ) {
    var modded = false;
    var trackOnly = app.additionalSettings['trackOnly'] == true;
    var versionDetectionIsStandard =
        app.additionalSettings['versionDetection'] == true;
    var naiveStandardVersionDetection =
        app.additionalSettings['naiveStandardVersionDetection'] == true ||
        SourceProvider()
            .getSource(app.url, overrideSource: app.overrideSource)
            .naiveStandardVersionDetection;
    String? realInstalledVersion =
        app.additionalSettings['useVersionCodeAsOSVersion'] == true
        ? installedInfo?.versionCode?.toString()
        : installedInfo?.versionName;
    // FIRST, COMPARE THE APP'S REPORTED AND REAL INSTALLED VERSIONS, WHERE ONE IS NULL
    if (installedInfo == null && app.installedVersion != null && !trackOnly) {
      // App says it's installed but isn't really (and isn't track only) - set to not installed
      app.installedVersion = null;
      modded = true;
    } else if (realInstalledVersion != null && app.installedVersion == null) {
      // App says it's not installed but really is - set to installed and use real package versionName (or versionCode if chosen)
      app.installedVersion = realInstalledVersion;
      modded = true;
    }
    // SECOND, RECONCILE DIFFERENCES BETWEEN THE APP'S REPORTED AND REAL INSTALLED VERSIONS, WHERE NEITHER IS NULL
    if (realInstalledVersion != null &&
        realInstalledVersion != app.installedVersion &&
        versionDetectionIsStandard) {
      // App's reported version and real version don't match (and it uses standard version detection)
      // If they share a standard format (and are still different under it), update the reported version accordingly
      var correctedInstalledVersion = reconcileVersionDifferences(
        realInstalledVersion,
        app.installedVersion!,
      );
      if (correctedInstalledVersion?.key == false) {
        app.installedVersion = correctedInstalledVersion!.value;
        modded = true;
      } else if (naiveStandardVersionDetection) {
        app.installedVersion = realInstalledVersion;
        modded = true;
      }
    }
    // THIRD, RECONCILE THE APP'S REPORTED INSTALLED AND LATEST VERSIONS
    if (app.installedVersion != null &&
        app.installedVersion != app.latestVersion &&
        versionDetectionIsStandard) {
      // App's reported installed and latest versions don't match (and it uses standard version detection)
      // If they share a standard format, make sure the App's reported installed version uses that format
      var correctedInstalledVersion = reconcileVersionDifferences(
        app.installedVersion!,
        app.latestVersion,
      );
      if (correctedInstalledVersion?.key == true) {
        app.installedVersion = correctedInstalledVersion!.value;
        modded = true;
      }
    }
    // FOURTH, DISABLE VERSION DETECTION IF ENABLED AND THE REPORTED/REAL INSTALLED VERSIONS ARE NOT STANDARDIZED
    if (installedInfo != null &&
        versionDetectionIsStandard &&
        !isVersionDetectionPossible(
          AppInMemory(app, null, installedInfo, null),
        )) {
      app.additionalSettings['versionDetection'] = false;
      app.installedVersion = app.latestVersion;
      logs.add('Could not reconcile version formats for: ${app.id}');
      modded = true;
    }

    return modded ? app : null;
  }

  MapEntry<bool, String>? reconcileVersionDifferences(
    String templateVersion,
    String comparisonVersion,
  ) {
    // Returns null if the versions don't share a common standard format
    // Returns <true, comparisonVersion> if they share a common format and are equal
    // Returns <false, templateVersion> if they share a common format but are not equal
    // templateVersion must fully match a standard format, while comparisonVersion can have a substring match
    var templateVersionFormats = findStandardFormatsForVersion(
      templateVersion,
      true,
    );
    var comparisonVersionFormats = findStandardFormatsForVersion(
      comparisonVersion,
      true,
    );
    if (comparisonVersionFormats.isEmpty) {
      comparisonVersionFormats = findStandardFormatsForVersion(
        comparisonVersion,
        false,
      );
    }
    var commonStandardFormats = templateVersionFormats.intersection(
      comparisonVersionFormats,
    );
    if (commonStandardFormats.isEmpty) {
      return null;
    }
    for (String pattern in commonStandardFormats) {
      if (doStringsMatchUnderRegEx(
        pattern,
        comparisonVersion,
        templateVersion,
      )) {
        return MapEntry(true, comparisonVersion);
      }
    }
    return MapEntry(false, templateVersion);
  }

  bool doStringsMatchUnderRegEx(String pattern, String value1, String value2) {
    var r = RegExp(pattern);
    var m1 = r.firstMatch(value1);
    var m2 = r.firstMatch(value2);
    return m1 != null && m2 != null
        ? value1.substring(m1.start, m1.end) ==
              value2.substring(m2.start, m2.end)
        : false;
  }

  Future<void> loadApps({String? singleId}) async {
    while (loadingApps) {
      await Future.delayed(const Duration(microseconds: 1));
    }
    loadingApps = true;
    notifyListeners();
    var sp = SourceProvider();
    List<List<String>> errors = [];
    var installedAppsData = await getAllInstalledInfo();
    List<String> removedAppIds = [];
    await Future.wait(
      (await getAppsDir()) // Parse Apps from JSON
          .listSync()
          .map((item) async {
            App? app;
            if (item.path.toLowerCase().endsWith('.json') &&
                (singleId == null ||
                    item.path.split('/').last.toLowerCase() ==
                        '${singleId.toLowerCase()}.json')) {
              try {
                app = App.fromJson(
                  jsonDecode(File(item.path).readAsStringSync()),
                );
              } catch (err) {
                if (err is FormatException) {
                  logs.add(
                    'Corrupt JSON when loading App (will be ignored): $err',
                  );
                  item.renameSync('${item.path}.corrupt');
                } else {
                  rethrow;
                }
              }
            }
            if (app != null && app.id.trim().isEmpty) {
              logs.add('Ignoring App with an empty ID: ${item.path}');
              app = null;
            }
            if (app != null) {
              // Save the app to the in-memory list without grabbing any OS info first
              apps.update(
                app.id,
                (value) => AppInMemory(
                  app!,
                  value.downloadProgress,
                  value.installedInfo,
                  value.icon,
                ),
                ifAbsent: () => AppInMemory(app!, null, null, null),
              );
              notifyListeners();
              try {
                // Try getting the app's source to ensure no invalid apps get loaded
                // Handle removed overrideSource gracefully by clearing it if source doesn't exist
                String? overrideSource = app.overrideSource;
                if (overrideSource != null &&
                    !sp.sourceExists(overrideSource)) {
                  // Clear the removed overrideSource and update the app using lightweight method
                  app.overrideSource = null;
                  overrideSource = null;
                  await persistAppJsonOnly(app, updateMemory: true);
                }
                sp.getSource(app.url, overrideSource: overrideSource);
                // If the app is installed, grab its OS data and reconcile install statuses
                PackageInfo? installedInfo;
                try {
                  installedInfo = installedAppsData.firstWhere(
                    (i) => i.packageName == app!.id,
                  );
                } catch (e) {
                  // If the app isn't installed the above throws an error
                }
                // Reconcile differences between the installed and recorded install info
                var moddedApp = getCorrectedInstallStatusAppIfPossible(
                  app,
                  installedInfo,
                );
                if (moddedApp != null) {
                  app = moddedApp;
                  // Note the app ID if it was uninstalled externally
                  if (moddedApp.installedVersion == null) {
                    removedAppIds.add(moddedApp.id);
                  }
                }
                // Update the app in memory with install info and corrections
                apps.update(
                  app.id,
                  (value) => AppInMemory(
                    app!,
                    value.downloadProgress,
                    installedInfo,
                    value.icon,
                  ),
                  ifAbsent: () => AppInMemory(app!, null, installedInfo, null),
                );
                notifyListeners();
              } catch (e) {
                errors.add([app!.id, app.finalName, e.toString()]);
              }
            }
          }),
    );
    if (errors.isNotEmpty) {
      removeApps(errors.map((e) => e[0]).toList());
      NotificationsProvider().notify(
        AppsRemovedNotification(errors.map((e) => [e[1], e[2]]).toList()),
      );
    }
    // Delete externally uninstalled Apps if needed
    if (removedAppIds.isNotEmpty) {
      if (removedAppIds.isNotEmpty) {
        if (settingsProvider.removeOnExternalUninstall) {
          await removeApps(removedAppIds);
        }
      }
    }
    loadingApps = false;
    notifyListeners();
  }

  Future<void> updateAppIcon(String? appId) async {
    if (apps[appId]?.icon == null) {
      final app = apps[appId]?.app;
      Uint8List? icon;

      // Try installed app icon first
      icon = await apps[appId]?.installedInfo?.applicationInfo?.getAppIcon();

      // If no installed icon, try remote URL
      if (icon == null &&
          app?.remoteIconURL != null &&
          app!.remoteIconURL!.isNotEmpty) {
        try {
          final response = await http.get(Uri.parse(app.remoteIconURL!));
          if (response.statusCode == 200) {
            icon = response.bodyBytes;
          }
        } catch (e) {
          // Failed to download remote icon, continue with null
        }
      }

      if (icon != null) {
        final currentAppInMemory = apps[appId];
        apps.update(
          apps[appId]!.app.id,
          (value) => AppInMemory(
            apps[appId]!.app,
            currentAppInMemory?.downloadProgress,
            currentAppInMemory?.installedInfo,
            icon,
          ),
          ifAbsent: () => AppInMemory(
            apps[appId]!.app,
            null,
            apps[appId]!.installedInfo,
            icon,
          ),
        );
      }
    }
  }

  Future<void> saveApps(
    List<App> apps, {
    bool attemptToCorrectInstallStatus = true,
    bool onlyIfExists = true,
  }) async {
    await Future.wait(
      apps.map((a) async {
        var app = a.deepCopy();
        PackageInfo? info = await getInstalledInfo(app.id);
        var icon = await info?.applicationInfo?.getAppIcon();
        app.name = await (info?.applicationInfo?.getAppLabel()) ?? app.name;
        if (attemptToCorrectInstallStatus) {
          app = getCorrectedInstallStatusAppIfPossible(app, info) ?? app;
        }
        if (!onlyIfExists || this.apps.containsKey(app.id)) {
          String filePath = '${(await getAppsDir()).path}/${app.id}.json';
          File('$filePath.tmp')
              .writeAsStringSync(jsonEncode(app.toJson())); // #2089
          File('$filePath.tmp').renameSync(filePath);
        }
        try {
          this.apps.update(
            app.id,
            (value) => AppInMemory(app, value.downloadProgress, info, icon),
            ifAbsent: onlyIfExists
                ? null
                : () => AppInMemory(app, null, info, icon),
          );
        } catch (e) {
          if (e is! ArgumentError || e.name != 'key') {
            rethrow;
          }
        }
      }),
    );
    notifyListeners();
    // Export safely without blocking, handle errors gracefully
    unawaited(
      export(isAuto: true).catchError((e) {
        // Log export errors but don't crash the app
        // Export failures shouldn't prevent the main operation from completing
        return null;
      }),
    );
  }

  /// Lightweight method for load-time corrections that avoids expensive operations
  /// Only writes JSON file and updates in-memory map without:
  /// - getInstalledInfo() calls
  /// - icon/label retrieval
  /// - auto-export triggers
  Future<void> persistAppJsonOnly(App app, {bool updateMemory = true}) async {
    if (!apps.containsKey(app.id)) {
      return;
    }

    String filePath = '${(await getAppsDir()).path}/${app.id}.json';
    File('$filePath.tmp').writeAsStringSync(jsonEncode(app.toJson()));
    File('$filePath.tmp').renameSync(filePath);

    if (updateMemory) {
      try {
        apps.update(
          app.id,
          (value) => AppInMemory(
            app,
            value.downloadProgress,
            value.installedInfo,
            value.icon,
          ),
          ifAbsent: () => AppInMemory(app, null, null, null),
        );
      } catch (e) {
        if (e is! ArgumentError || e.name != 'key') {
          rethrow;
        }
      }
    }
  }

  Future<List<App>> removeApps(List<String> appIds) async {
    List<App> removedApps = [];
    var apkFiles = APKDir.listSync();
    await Future.wait(
      appIds.map((appId) async {
        File file = File('${(await getAppsDir()).path}/$appId.json');
        if (file.existsSync()) {
          // Read the app data before deletion for undo functionality
          String jsonString = file.readAsStringSync();
          removedApps.add(App.fromJson(jsonDecode(jsonString)));
          deleteFile(file);
        }
        apkFiles
            .where(
              (element) => element.path.split('/').last.startsWith('$appId-'),
            )
            .forEach((element) {
              element.delete(recursive: true);
            });
        if (apps.containsKey(appId)) {
          apps.remove(appId);
        }
      }),
    );
    if (appIds.isNotEmpty) {
      notifyListeners();
      // Export safely without blocking, handle errors gracefully
      unawaited(
        export(isAuto: true).catchError((e) {
          // Log export errors but don't crash the app
          // Export failures shouldn't prevent app removal from completing
          return null;
        }),
      );
    }
    return removedApps;
  }

  Future<void> undoRestoreApps(List<App> appsToRestore) async {
    await saveApps(appsToRestore);
    notifyListeners();
    // Export safely without blocking, handle errors gracefully
    unawaited(
      export(isAuto: true).catchError((e) {
        // Log export errors but don't crash the app
        return null;
      }),
    );
  }

  Future<List<App>?> removeAppsWithModal(
    BuildContext context,
    List<App> apps,
  ) async {
    var showUninstallOption = apps
        .where(
          (a) =>
              a.installedVersion != null &&
              a.additionalSettings['trackOnly'] != true,
        )
        .isNotEmpty;

    bool rmAppEntry = true;
    bool uninstallAppFromDevice = false;

    var values = await showDialog<Map<String, bool>?>(
      context: context,
      builder: (BuildContext ctx) {
        return StatefulBuilder(
          builder: (context, setState) {
            return AlertDialog(
              title: Text('removeAppQuestion'.plural(apps.length)),
              content: !showUninstallOption
                  ? null
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SwitchListTile(
                          title: Text('removeFromUpdatium'.t()),
                          value: rmAppEntry,
                          onChanged: (value) {
                            setState(() {
                              rmAppEntry = value;
                            });
                          },
                        ),
                        SwitchListTile(
                          title: Text('uninstallFromDevice'.t()),
                          value: uninstallAppFromDevice,
                          onChanged: (value) {
                            setState(() {
                              uninstallAppFromDevice = value;
                            });
                          },
                        ),
                      ],
                    ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(null),
                  child: Text('cancel'.t()),
                ),
                M3EButton(
                  style: M3EButtonStyle.filled,
                  decoration: M3EButtonDecoration.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.error,
                    foregroundColor: Theme.of(context).colorScheme.onError,
                  ),
                  onPressed: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(ctx).pop({
                      'rmAppEntry': rmAppEntry,
                      'uninstallApp': uninstallAppFromDevice,
                    });
                  },
                  child: Text('continue'.t()),
                ).withMaterialUiTheme(ctx),
              ],
            );
          },
        );
      },
    );
    if (values != null) {
      bool uninstall = values['uninstallApp'] == true && showUninstallOption;
      bool remove = values['rmAppEntry'] == true || !showUninstallOption;
      if (uninstall) {
        for (var i = 0; i < apps.length; i++) {
          if (apps[i].installedVersion != null) {
            uninstallApp(apps[i].id);
            apps[i].installedVersion = null;
          }
        }
        await saveApps(apps, attemptToCorrectInstallStatus: false);
      }
      List<App>? removedApps;
      if (remove) {
        removedApps = await removeApps(apps.map((e) => e.id).toList());
      }
      return removedApps;
    }
    return null;
  }

  Future<void> openAppSettings(String appId) async {
    final AndroidIntent intent = AndroidIntent(
      action: 'action_application_details_settings',
      data: 'package:$appId',
    );
    await intent.launch();
  }

  void addMissingCategories(SettingsProvider settingsProvider) {
    var cats = settingsProvider.categories;
    apps.forEach((key, value) {
      for (var c in value.app.categories) {
        if (!cats.containsKey(c)) {
          cats[c] = settingsProvider.themeColor.toARGB32();
        }
      }
    });
    settingsProvider.setCategories(cats, appsProvider: this);
  }

  Future<App?> checkUpdate(String appId) async {
    App? currentApp = apps[appId]!.app;
    // Pause update checks until the user resolves a pending repo rename.
    if (currentApp.hasPendingRepoRename) {
      return null;
    }
    SourceProvider sourceProvider = SourceProvider();
    App newApp = await sourceProvider.getApp(
      sourceProvider.getSource(
        currentApp.url,
        overrideSource: currentApp.overrideSource,
      ),
      currentApp.url,
      currentApp.additionalSettings,
      currentApp: currentApp,
    );
    if (currentApp.preferredApkIndex < newApp.apkUrls.length) {
      newApp.preferredApkIndex = currentApp.preferredApkIndex;
    }
    await saveApps([newApp]);
    return newApp.latestVersion != currentApp.latestVersion ? newApp : null;
  }

  List<String> getAppsSortedByUpdateCheckTime({
    DateTime? ignoreAppsCheckedAfter,
    bool onlyCheckInstalledOrTrackOnlyApps = false,
  }) {
    List<String> appIds = apps.values
        .where(
          (app) =>
              app.app.lastUpdateCheck == null ||
              ignoreAppsCheckedAfter == null ||
              app.app.lastUpdateCheck!.isBefore(ignoreAppsCheckedAfter),
        )
        .where((app) {
          if (!onlyCheckInstalledOrTrackOnlyApps) {
            return true;
          } else {
            return app.app.installedVersion != null ||
                app.app.additionalSettings['trackOnly'] == true;
          }
        })
        .map((e) => e.app.id)
        .toList();
    appIds.sort(
      (a, b) =>
          (apps[a]!.app.lastUpdateCheck ??
                  DateTime.fromMicrosecondsSinceEpoch(0))
              .compareTo(
                apps[b]!.app.lastUpdateCheck ??
                    DateTime.fromMicrosecondsSinceEpoch(0),
              ),
    );
    return appIds;
  }

  Future<List<App>> checkUpdates({
    DateTime? ignoreAppsCheckedAfter,
    bool throwErrorsForRetry = false,
    List<String>? specificIds,
    SettingsProvider? sp,
  }) async {
    SettingsProvider settingsProvider = sp ?? this.settingsProvider;
    List<App> updates = [];
    MultiAppMultiError errors = MultiAppMultiError();
    if (!gettingUpdates) {
      gettingUpdates = true;
      try {
        List<String> appIds = getAppsSortedByUpdateCheckTime(
          ignoreAppsCheckedAfter: ignoreAppsCheckedAfter,
          onlyCheckInstalledOrTrackOnlyApps:
              settingsProvider.onlyCheckInstalledOrTrackOnlyApps,
        );
        if (specificIds != null) {
          appIds = appIds.where((aId) => specificIds.contains(aId)).toList();
        }
        await Future.wait(
          appIds.map((appId) async {
            App? newApp;
            try {
              newApp = await checkUpdate(appId);
            } catch (e) {
              if ((e is RateLimitError || e is SocketException) &&
                  throwErrorsForRetry) {
                rethrow;
              }
              if (e is RepositoryRenamedError) {
                await updatePendingRepoRename(appId, e.newUrl);
              } else if (e is NotReproducibleError) {
                // "Reproducible builds only" is on and no release
                // is confirmed reproducible: not a failure. Stay on the
                // current version, with no retry and no error notification.
                logs.add(
                  'No reproducible release for $appId - keeping current version.',
                );
              } else {
                errors.add(appId, e, appName: apps[appId]?.name);
              }
            }
            if (newApp != null) {
              updates.add(newApp);
            }
          }),
          eagerError: true,
        );
      } finally {
        gettingUpdates = false;
      }
    }
    if (errors.idsByErrorString.isNotEmpty) {
      var res = <String, dynamic>{};
      res['errors'] = errors;
      res['updates'] = updates;
      throw res;
    }
    return updates;
  }

  List<String> findExistingUpdates({
    bool installedOnly = false,
    bool nonInstalledOnly = false,
  }) {
    List<String> updateAppIds = [];
    List<String> appIds = apps.keys.toList();
    for (int i = 0; i < appIds.length; i++) {
      App? app = apps[appIds[i]]!.app;
      if (app.installedVersion != app.latestVersion &&
          (!installedOnly || !nonInstalledOnly)) {
        if ((app.installedVersion == null &&
                (nonInstalledOnly || !installedOnly) ||
            (app.installedVersion != null &&
                (installedOnly || !nonInstalledOnly)))) {
          updateAppIds.add(app.id);
        }
      }
    }
    return updateAppIds;
  }

  Map<String, dynamic> generateExportJSON({
    List<String>? appIds,
    int? overrideExportSettings,
  }) {
    Map<String, dynamic> finalExport = {};
    finalExport['apps'] = apps.values
        .where((e) {
          if (appIds == null) {
            return true;
          } else {
            return appIds.contains(e.app.id);
          }
        })
        .map((e) => e.app.toJson())
        .toList();
    int shouldExportSettings = settingsProvider.exportSettings;
    if (overrideExportSettings != null) {
      shouldExportSettings = overrideExportSettings;
    }
    if (shouldExportSettings > 0) {
      var settingsValueKeys = settingsProvider.prefs?.getKeys().toSet();
      if (shouldExportSettings < 2) {
        settingsValueKeys?.removeWhere((k) => k.endsWith('-creds'));
      }
      finalExport['settings'] = Map<String, Object?>.fromEntries(
        (settingsValueKeys
                ?.map((key) => MapEntry(key, settingsProvider.prefs?.get(key)))
                .toList()) ??
            [],
      );
    }
    return finalExport;
  }

  Future<String?> export({
    bool pickOnly = false,
    isAuto = false,
    SettingsProvider? sp,
  }) async {
    if (exportInProgress && !isAuto) {
      throw UpdatiumError('exportAlreadyInProgress'.t());
    }

    SettingsProvider settingsProvider = sp ?? this.settingsProvider;
    var exportDir = await settingsProvider.getExportDir();

    if (isAuto) {
      if (settingsProvider.autoExportOnChanges != true) {
        return null;
      }
      if (exportDir == null) {
        return null;
      }
      // List and delete auto-export files using docman
      try {
        final docFileResult = await DocumentFile.fromUri(exportDir.toString());
        final dirDocFile = await docFileResult?.get();
        if (dirDocFile != null) {
          final files = await dirDocFile.listDocuments();
          final autoFiles = files
              .where((f) => f.name.endsWith('-auto.json'))
              .toList();

          for (var file in autoFiles) {
            await file.delete();
          }
        }
      } catch (e) {
        // Handle error silently or log if needed
        debugPrint('Error cleaning auto-export files: $e');
      }
    }

    if (exportDir == null || pickOnly) {
      await settingsProvider.pickExportDir();
      exportDir = await settingsProvider.getExportDir();
    }
    if (exportDir == null) {
      return null;
    }

    String? returnPath;
    if (!pickOnly) {
      exportInProgress = true;
      notifyListeners();

      try {
        var encoder = const JsonEncoder.withIndent("    ");
        Map<String, dynamic> finalExport = generateExportJSON();
        // Create export file using docman
        if (exportDir.toString().isEmpty) {
          throw UpdatiumError('exportDirUriEmpty'.t());
        }
        final docFileResult = await DocumentFile.fromUri(exportDir.toString());
        final dirDocFile = await docFileResult?.get();
        if (dirDocFile != null) {
          final fileName =
              '${'updatiumExportHyphenatedLowercase'.t()}-${DateTime.now().toIso8601String().replaceAll(':', '-')}${isAuto ? '-auto' : ''}.json';

          try {
            final result = await dirDocFile.createFile(
              name: fileName,
              bytes: Uint8List.fromList(
                utf8.encode(encoder.convert(finalExport)),
              ),
            );

            if (result == null) {
              throw UpdatiumError('failedToCreateExportFile'.t());
            }
          } catch (e) {
            // Handle MIME type detection errors specifically
            if (e.toString().contains('mime type') ||
                e.toString().contains('extension')) {
              // Try with a simpler filename to avoid extension parsing issues
              final simpleFileName = 'updatium-export.json';
              try {
                final fallbackResult = await dirDocFile.createFile(
                  name: simpleFileName,
                  bytes: Uint8List.fromList(
                    utf8.encode(encoder.convert(finalExport)),
                  ),
                );
                if (fallbackResult == null) {
                  throw UpdatiumError('failedToCreateExportFile'.t());
                }
              } catch (fallbackError) {
                throw UpdatiumError(
                  '${'failedToExport'.t()}: MIME type detection error - ${fallbackError.toString()}',
                );
              }
            } else {
              throw UpdatiumError('${'failedToExport'.t()}: ${e.toString()}');
            }
          }
        } else {
          throw UpdatiumError('exportDirNotAccessible'.t());
        }
      } catch (e) {
        if (e is UpdatiumError) {
          rethrow;
        }
        debugPrint('Export error: $e');
        throw UpdatiumError('${'failedToExport'.t()}: ${e.toString()}');
      } finally {
        exportInProgress = false;
        notifyListeners();
      }

      returnPath = exportDir.pathSegments
          .join('/')
          .replaceFirst('tree/primary:', '/');
    }
    return returnPath;
  }

  Future<MapEntry<List<App>, bool>> import(String appsJSON) async {
    var decodedJSON = jsonDecode(appsJSON);
    var newFormat = decodedJSON is! List;
    List<App> importedApps =
        ((newFormat ? decodedJSON['apps'] : decodedJSON) as List<dynamic>)
            .map((e) => App.fromJson(e))
            .toList();
    while (loadingApps) {
      await Future.delayed(const Duration(microseconds: 1));
    }
    for (App a in importedApps) {
      var installedInfo = await getInstalledInfo(a.id, printErr: false);
      a.installedVersion =
          a.additionalSettings['useVersionCodeAsOSVersion'] == true
          ? installedInfo?.versionCode.toString()
          : installedInfo?.versionName;
    }
    await saveApps(importedApps, onlyIfExists: false);
    notifyListeners();
    if (newFormat && decodedJSON['settings'] != null) {
      var settingsMap = decodedJSON['settings'] as Map<String, Object?>;
      settingsMap.forEach((key, value) {
        if (value is int) {
          settingsProvider.prefs?.setInt(key, value);
        } else if (value is double) {
          settingsProvider.prefs?.setDouble(key, value);
        } else if (value is bool) {
          settingsProvider.prefs?.setBool(key, value);
        } else if (value is List) {
          settingsProvider.prefs?.setStringList(
            key,
            value.map((e) => e?.toString() ?? '').toList(),
          );
        } else if (value != null) {
          settingsProvider.prefs?.setString(key, value.toString());
        }
      });
    }
    return MapEntry<List<App>, bool>(
      importedApps,
      newFormat && decodedJSON['settings'] != null,
    );
  }

  @override
  void dispose() {
    foregroundSubscription?.cancel();
    super.dispose();
  }

  Future<List<List<String>>> addAppsByURL(
    List<String> urls, {
    AppSource? sourceOverride,
    Future<String?> Function(App app)? onDuplicate,
  }) async {
    List<dynamic> results = await SourceProvider().getAppsByURLNaive(
      urls,
      alreadyAddedUrls: apps.values.map((e) => e.app.url).toList(),
      sourceOverride: sourceOverride,
      onDuplicate: onDuplicate,
    );
    List<App> pps = results[0];
    Map<String, dynamic> errorsMap = results[1];
    for (var app in pps) {
      var alreadyExists =
          apps.containsKey(app.id) ||
          (onDuplicate == null && apps.values.any((e) => e.app.url == app.url));
      if (alreadyExists) {
        errorsMap.addAll({app.id: t('appAlreadyAdded')});
      } else {
        await saveApps([app], onlyIfExists: false);
      }
    }
    List<List<String>> errors = errorsMap.keys.map((e) {
      // Log detailed error internally for debugging
      // Log error internally without sensitive URL components
      final uri = Uri.tryParse(e);
      final sanitizedUrl = uri != null
          ? uri.replace(userInfo: '').toString()
          : e;
      debugPrint('Import error for $sanitizedUrl: ${errorsMap[e]}');

      // Return user-friendly error message
      String userMessage;
      final errorDetail = errorsMap[e].toString();

      // Categorize errors and provide user-friendly messages
      if (errorDetail.contains('timeout') ||
          errorDetail.contains('connection')) {
        userMessage = 'networkError'.t();
      } else if (errorDetail.contains('404') ||
          errorDetail.contains('not found')) {
        userMessage = 'appNotFound'.t();
      } else if (errorDetail.contains('parse') ||
          errorDetail.contains('format')) {
        userMessage = 'invalidUrlFormat'.t();
      } else if (errorDetail.contains('permission') ||
          errorDetail.contains('access')) {
        userMessage = 'accessDenied'.t();
      } else {
        userMessage = 'importFailed'.t();
      }

      return [e, userMessage];
    }).toList();
    return errors;
  }
}

class AppFilePicker extends StatefulWidget {
  const AppFilePicker({
    super.key,
    required this.app,
    this.initVal,
    this.archs,
    this.pickAnyAsset = false,
    this.progressIndicatorStep,
    this.progressIndicatorTotal,
  });

  final App app;
  final MapEntry<String, String>? initVal;
  final List<String>? archs;
  final bool pickAnyAsset;
  final int? progressIndicatorStep;
  final int? progressIndicatorTotal;

  @override
  State<AppFilePicker> createState() => _AppFilePickerState();
}

class _AppFilePickerState extends State<AppFilePicker> {
  MapEntry<String, String>? fileUrl;

  @override
  Widget build(BuildContext context) {
    fileUrl ??= widget.initVal;
    var urlsToSelectFrom = widget.app.apkUrls;
    if (widget.pickAnyAsset) {
      urlsToSelectFrom = [...urlsToSelectFrom, ...widget.app.otherAssetUrls];
    }
    // final showProgress =
    //    widget.progressIndicatorStep != null &&
    //    widget.progressIndicatorTotal != null;
    // final progressText = showProgress
    //    ? '${widget.progressIndicatorStep}/${widget.progressIndicatorTotal}'
    //    : '';

    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(null),
          ),
          title: Text(
            widget.pickAnyAsset
                ? t('selectX', args: [lowerCaseIfEnglish('releaseAsset'.t())])
                : 'pickAnAPK'.t(),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(context).pop(null);
              },
              child: Text('cancel'.t()),
            ),
            M3EButton(
              style: M3EButtonStyle.filled,
              onPressed: () {
                HapticFeedback.selectionClick();
                Navigator.of(context).pop(fileUrl);
              },
              child: Text('continue'.t()),
            ).withMaterialUiTheme(context),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    urlsToSelectFrom.length > 1
                        ? Text(
                            t(
                              'appHasMoreThanOnePackage',
                              args: [widget.app.finalName],
                            ),
                          )
                        : const SizedBox.shrink(),
                    const SizedBox(height: 16),
                    RadioGroup<String>(
                      groupValue: fileUrl?.value,
                      onChanged: (String? value) {
                        setState(() {
                          fileUrl = urlsToSelectFrom
                              .where((e) => e.value == value)
                              .first;
                        });
                      },
                      child: Column(
                        children: urlsToSelectFrom
                            .map(
                              (u) => RadioListTile<String>(
                                title: Text(u.key),
                                value: u.value,
                              ),
                            )
                            .toList(),
                      ),
                    ),
                    if (widget.archs != null) const SizedBox(height: 16),
                    if (widget.archs != null)
                      Text(
                        widget.archs!.length == 1
                            ? t('deviceSupportsXArch', args: [widget.archs![0]])
                            : 'deviceSupportsFollowingArchs'.t() +
                                  list2FriendlyString(
                                    widget.archs!.map((e) => '\'$e\'').toList(),
                                  ),
                        style: const TextStyle(fontSize: 12),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class APKOriginWarningDialog extends StatefulWidget {
  const APKOriginWarningDialog({
    super.key,
    required this.sourceUrl,
    required this.apkUrl,
  });

  final String sourceUrl;
  final String apkUrl;

  @override
  State<APKOriginWarningDialog> createState() => _APKOriginWarningDialogState();
}

class _APKOriginWarningDialogState extends State<APKOriginWarningDialog> {
  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      scrollable: true,
      title: Text('warning'.t()),
      content: Text(
        t(
          'sourceIsXButPackageFromYPrompt',
          args: [
            Uri.parse(widget.sourceUrl).host,
            Uri.parse(widget.apkUrl).host,
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(context).pop(null);
          },
          child: Text('cancel'.t()),
        ),
        M3EButton(
          style: M3EButtonStyle.filled,
          onPressed: () {
            context.read<SettingsProvider>().selectionClick();
            Navigator.of(context).pop(true);
          },
          child: Text('yes'.t()),
        ).withMaterialUiTheme(context),
      ],
    );
  }
}

/// Background updater function
///
/// @param `List<MapEntry<String, int>>?` toCheck: The appIds to check for updates (with the number of previous attempts made per appid) (defaults to all apps)
///
/// @param `List<String>?` toInstall: The appIds to attempt to update (if empty - which is the default - all pending updates are taken)
///
/// When toCheck is empty, the function is in "install mode" (else it is in "update mode").
/// In update mode, all apps in toCheck are checked for updates (in parallel).
/// If an update is available and it cannot be installed silently, the user is notified of the available update.
/// If there are any errors, we recursively call the same function with retry count for the relevant apps decremented (if zero, the user is notified).
///
/// Once all update checks are complete, the task is run again in install mode.
/// In this mode, all pending silent updates are downloaded (in parallel) and installed in the background.
/// If there is an error, the user is notified.
///
Future<void> bgUpdateCheck(String taskId, Map<String, dynamic>? params) async {
  // ignore: avoid_print
  print('BG task started $taskId: ${params.toString()}');
  WidgetsFlutterBinding.ensureInitialized();
  await loadTranslations();

  LogsProvider logs = LogsProvider();
  NotificationsProvider notificationsProvider = NotificationsProvider();
  AppsProvider appsProvider = AppsProvider(isBg: true);
  await appsProvider.loadApps();

  int maxAttempts = 4;
  int maxRetryWaitSeconds = 5;

  var netResult = await (Connectivity().checkConnectivity());
  if (netResult.contains(ConnectivityResult.none) ||
      netResult.isEmpty ||
      (netResult.contains(ConnectivityResult.vpn) && netResult.length == 1)) {
    logs.add('BG update task: No network.');
    return;
  }

  params ??= {};

  bool firstEverUpdateTask =
      DateTime.fromMillisecondsSinceEpoch(0)
          .compareTo(appsProvider.settingsProvider.lastCompletedBGCheckTime) ==
      0;

  List<MapEntry<String, int>> toCheck = <MapEntry<String, int>>[
    ...(params['toCheck']
            ?.map(
              (entry) => MapEntry<String, int>(
                entry['key'] as String,
                entry['value'] as int,
              ),
            )
            .toList() ??
        appsProvider
            .getAppsSortedByUpdateCheckTime(
              ignoreAppsCheckedAfter: params['toCheck'] == null
                  ? firstEverUpdateTask
                        ? null
                        : appsProvider.settingsProvider.lastCompletedBGCheckTime
                  : null,
              onlyCheckInstalledOrTrackOnlyApps: appsProvider
                  .settingsProvider
                  .onlyCheckInstalledOrTrackOnlyApps,
            )
            .map((e) => MapEntry(e, 0))),
  ];
  List<MapEntry<String, int>> toInstall = <MapEntry<String, int>>[
    ...(params['toInstall']
            ?.map(
              (entry) => MapEntry<String, int>(
                entry['key'] as String,
                entry['value'] as int,
              ),
            )
            .toList() ??
        (<List<MapEntry<String, int>>>[])),
  ];

  var networkRestricted =
      appsProvider.settingsProvider.bgUpdatesOnWiFiOnly &&
      !netResult.contains(ConnectivityResult.wifi) &&
      !netResult.contains(ConnectivityResult.ethernet);

  var chargingRestricted =
      appsProvider.settingsProvider.bgUpdatesWhileChargingOnly &&
      (await Battery().batteryState) != BatteryState.charging;

  if (networkRestricted) {
    logs.add('BG update task: Network restriction in effect.');
  }

  if (chargingRestricted) {
    logs.add('BG update task: Charging restriction in effect.');
  }

  if (toCheck.isNotEmpty) {
    // Task is either in update mode or install mode
    // If in update mode, we check for updates.
    // We divide the results into 4 groups:
    // - toNotify - Apps with updates that the user will be notified about (can't be silently installed)
    // - toThrow - Apps with update check errors that the user will be notified about (no retry)
    // After grouping the updates, we take care of toNotify and toThrow first
    // Then we run the function again in install mode (toCheck is empty)

    var enoughTimePassed =
        appsProvider.settingsProvider.updateInterval != 0 &&
        appsProvider.settingsProvider.lastCompletedBGCheckTime
            .add(
              Duration(minutes: appsProvider.settingsProvider.updateInterval),
            )
            .isBefore(DateTime.now());
    if (!enoughTimePassed) {
      // ignore: avoid_print
      print(
        'BG update task: Too early for another check (last check was ${appsProvider.settingsProvider.lastCompletedBGCheckTime.toIso8601String()}, interval is ${appsProvider.settingsProvider.updateInterval}).',
      );
      return;
    }

    logs.add('BG update task: Started (${toCheck.length}).');

    // Init. vars.
    List<App> updates = []; // All updates found (silent and non-silent)
    List<App> toNotify =
        []; // All non-silent updates that the user will be notified about
    List<MapEntry<String, int>> toRetry =
        []; // All apps that got errors while checking
    var retryAfterXSeconds = 0;
    MultiAppMultiError?
    errors; // All errors including those that will lead to a retry
    MultiAppMultiError toThrow = MultiAppMultiError(); // All errors that will not lead to a retry, just a notification
    CheckingUpdatesNotification notif = CheckingUpdatesNotification(
      'apps'.plural(toCheck.length),
    ); // The notif. to show while checking

    try {
      // Check for updates
      notificationsProvider.notify(notif, cancelExisting: true);
      updates = await appsProvider.checkUpdates(
        specificIds: toCheck.map((e) => e.key).toList(),
        sp: appsProvider.settingsProvider,
      );
    } catch (e) {
      if (e is Map) {
        updates = e['updates'];
        errors = e['errors'];
        errors!.rawErrors.forEach((key, err) {
          logs.add(
            'BG update task: Got error on checking for $key \'${err.toString()}\'.',
          );

          var toCheckApp = toCheck.where((element) => element.key == key).first;
          if (toCheckApp.value < maxAttempts) {
            toRetry.add(MapEntry(toCheckApp.key, toCheckApp.value + 1));
            // Next task interval is based on the error with the longest retry time
            int minRetryIntervalForThisApp = err is RateLimitError
                ? (err.remainingMinutes * 60)
                : err is http.ClientException
                ? (15 * 60)
                : (toCheckApp.value + 1);
            if (minRetryIntervalForThisApp > maxRetryWaitSeconds) {
              minRetryIntervalForThisApp = maxRetryWaitSeconds;
            }
            if (minRetryIntervalForThisApp > retryAfterXSeconds) {
              retryAfterXSeconds = minRetryIntervalForThisApp;
            }
          } else {
            if (err is! RateLimitError) {
              toThrow.add(key, err, appName: errors?.appIdNames[key]);
            }
          }
        });
      } else {
        // We don't expect to ever get here in any situation so no need to catch (but log it in case)
        logs.add('Fatal error in BG update task: ${e.toString()}');
        rethrow;
      }
    } finally {
      notificationsProvider.cancel(notif.id);
    }

    // Filter out updates that will be installed silently (the rest go into toNotify)
    for (var i = 0; i < updates.length; i++) {
      var canInstallSilently = await appsProvider.canInstallSilently(
        updates[i],
      );
      if (networkRestricted || chargingRestricted || !canInstallSilently) {
        if (updates[i].additionalSettings['skipUpdateNotifications'] != true) {
          logs.add(
            'BG update task notifying for ${updates[i].id} (networkRestricted $networkRestricted, chargingRestricted: $chargingRestricted, canInstallSilently: $canInstallSilently).',
          );
          toNotify.add(updates[i]);
        }
      }
    }

    // Send the update notification
    if (toNotify.isNotEmpty) {
      notificationsProvider.notify(UpdateNotification(toNotify));
    }

    // Send the error notifications (grouped by error string)
    if (toThrow.rawErrors.isNotEmpty) {
      for (var element in toThrow.idsByErrorString.entries) {
        notificationsProvider.notify(
          ErrorCheckingUpdatesNotification(
            errors!.errorsAppsString(element.key, element.value),
            id: Random().nextInt(10000),
          ),
        );
      }
    }
    // if there are update checks to retry, schedule a retry task
    logs.add('BG update task: Done checking for updates.');
    if (toRetry.isNotEmpty) {
      logs.add(
        'BG update task $taskId: Will retry in $retryAfterXSeconds seconds (${toRetry.length} to retry, ${toInstall.length} to install).',
      );
      return await bgUpdateCheck(taskId, {
        'toCheck': toRetry
            .map((entry) => {'key': entry.key, 'value': entry.value})
            .toList(),
        'toInstall': toInstall
            .map((entry) => {'key': entry.key, 'value': entry.value})
            .toList(),
      });
    } else {
      // If there are no more update checks, call the function in install mode
      logs.add(
        'BG update task: Done checking for updates (${toRetry.length} to retry, ${toInstall.length} to install).',
      );
      return await bgUpdateCheck(taskId, {
        'toCheck': [],
        'toInstall': toInstall
            .map((entry) => {'key': entry.key, 'value': entry.value})
            .toList(),
      });
    }
  } else {
    // In install mode...
    // If you haven't explicitly been given updates to install, grab all available silent updates
    logs.add('BG install task: Started (${toInstall.length}).');
    if (toInstall.isEmpty && !networkRestricted && !chargingRestricted) {
      var temp = appsProvider.findExistingUpdates(installedOnly: true);
      for (var i = 0; i < temp.length; i++) {
        if (await appsProvider.canInstallSilently(
          appsProvider.apps[temp[i]]!.app,
        )) {
          toInstall.add(MapEntry(temp[i], 0));
        }
      }
    }
    if (toInstall.isNotEmpty) {
      var tempObtArr = toInstall.where(
        (element) =>
            element.key == updatiumId || element.key == '$updatiumId.fdroid',
      );
      if (tempObtArr.isNotEmpty) {
        // Move updatium to the end of the list as it must always install last
        var obt = tempObtArr.first;
        toInstall = moveStrToEndMapEntryWithCount(toInstall, obt);
      }
      // Loop through all updates and install each
      try {
        await appsProvider.downloadAndInstallLatestApps(
          toInstall.map((e) => e.key).toList(),
          null,
          notificationsProvider: notificationsProvider,
          forceParallelDownloads: true,
        );
      } catch (e) {
        if (e is MultiAppMultiError) {
          e.idsByErrorString.forEach((key, value) {
            notificationsProvider.notify(
              ErrorCheckingUpdatesNotification(e.errorsAppsString(key, value)),
            );
          });
        } else {
          // We don't expect to ever get here in any situation so no need to catch (but log it in case)
          logs.add('Fatal error in BG install task: ${e.toString()}');
          rethrow;
        }
      }
      logs.add('BG install task: Done installing updates.');
    }
  }
  appsProvider.settingsProvider.lastCompletedBGCheckTime = DateTime.now();
}
