import 'dart:io';

// ignore: deprecated_member_use
import 'package:material_ui/material_ui.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:android_package_installer/android_package_installer.dart';
import 'package:flutter/services.dart';
import 'package:updatium/utils/dynamic_color_m3e_bridge.dart';
import 'package:updatium/providers/logs_provider.dart';
import 'package:updatium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:updatium/services/slang_converter.dart';

class UpdatiumError {
  late String message;
  bool unexpected;
  UpdatiumError(this.message, {this.unexpected = false});
  @override
  String toString() {
    return message;
  }
}

class RateLimitError extends UpdatiumError {
  late int remainingMinutes;
  RateLimitError(this.remainingMinutes)
    : super(plural('tooManyRequestsTryAgainInMinutes', remainingMinutes));
}

class InvalidURLError extends UpdatiumError {
  InvalidURLError(String sourceName)
    : super(t('invalidURLForSource', args: [sourceName]));
}

class CredsNeededError extends UpdatiumError {
  CredsNeededError(String sourceName)
    : super(t('requiresCredentialsInSettings', args: [sourceName]));
}

class NoReleasesError extends UpdatiumError {
  NoReleasesError({String? note})
    : super(
        '${t('noReleaseFound')}${note?.isNotEmpty == true ? '\n\n$note' : ''}',
      );
}

/// Thrown when "Reproducible builds only" is on and none of the
/// available releases is confirmed reproducible. Not a real failure: update
/// checks skip it silently and keep the currently installed version.
class NotReproducibleError extends UpdatiumError {
  NotReproducibleError() : super(t('noReproducibleReleaseFound'));
}

class NoAPKError extends UpdatiumError {
  NoAPKError() : super(t('noAPKFound'));
}

class NoVersionError extends UpdatiumError {
  NoVersionError() : super(t('noVersionFound'));
}

class UnsupportedURLError extends UpdatiumError {
  UnsupportedURLError() : super(t('urlMatchesNoSource'));
}

class DowngradeError extends UpdatiumError {
  DowngradeError(int currentVersionCode, int newVersionCode)
    : super(
        '${t('cantInstallOlderVersion')} (versionCode $currentVersionCode ➔ $newVersionCode)',
      );
}

class InstallError extends UpdatiumError {
  InstallError(int code)
    : super(PackageInstallerStatus.byCode(code).name.substring(7));
}

class IDChangedError extends UpdatiumError {
  IDChangedError(String newId) : super('${t('appIdMismatch')} - $newId');
}

class RepositoryRenamedError extends UpdatiumError {
  final String oldUrl;
  final String newUrl;
  RepositoryRenamedError(this.oldUrl, this.newUrl) : super(t('repoRenamed'));
}

class NotImplementedError extends UpdatiumError {
  NotImplementedError() : super(t('functionNotImplemented'));
}

class DownloadCancelledError extends UpdatiumError {
  DownloadCancelledError() : super('');
}

class MultiAppMultiError extends UpdatiumError {
  Map<String, dynamic> rawErrors = {};
  Map<String, List<String>> idsByErrorString = {};
  Map<String, String> appIdNames = {};

  MultiAppMultiError() : super(t('placeholder'), unexpected: true);

  void add(String appId, dynamic error, {String? appName}) {
    if (error is SocketException) {
      error = error.message;
    }
    rawErrors[appId] = error;
    var string = error.toString();
    var tempIds = idsByErrorString.remove(string);
    tempIds ??= [];
    tempIds.add(appId);
    idsByErrorString.putIfAbsent(string, () => tempIds!);
    if (appName != null) {
      appIdNames[appId] = appName;
    }
  }

  String errorString(String appId, {bool includeIdsWithNames = false}) =>
      '${appIdNames.containsKey(appId) ? '${appIdNames[appId]}${includeIdsWithNames ? ' ($appId)' : ''}' : appId}: ${rawErrors[appId].toString()}';

  String errorsAppsString(
    String errString,
    List<String> appIds, {
    bool includeIdsWithNames = false,
  }) =>
      '$errString [${list2FriendlyString(appIds.map((id) => appIdNames.containsKey(id) == true ? '${appIdNames[id]}${includeIdsWithNames ? ' ($id)' : ''}' : id).toList())}]';

  @override
  String toString() => idsByErrorString.entries
      .map((e) => errorsAppsString(e.key, e.value))
      .join('\n\n');
}

void showMessage(dynamic e, BuildContext context, {bool isError = false}) {
  // User-initiated cancellations are silent — no snackbar or dialog needed.
  if (e is DownloadCancelledError) return;
  Provider.of<LogsProvider>(
    context,
    listen: false,
  ).add(e.toString(), level: isError ? LogLevels.error : LogLevels.info);
  if (e is String || (e is UpdatiumError && !e.unexpected)) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(e.toString())));
  } else {
    showDialog(
      context: context,
      builder: (BuildContext ctx) {
        return AlertDialog(
          scrollable: true,
          title: Text(
            e is MultiAppMultiError
                ? tr(isError ? 'someErrors' : 'updates')
                : tr(isError ? 'unexpectedError' : 'unknown'),
          ),
          content: GestureDetector(
            onLongPress: () {
              Clipboard.setData(ClipboardData(text: e.toString()));
              ScaffoldMessenger.of(
                context,
              ).showSnackBar(SnackBar(content: Text(t('copiedToClipboard'))));
            },
            child: Text(e.toString()),
          ),
          actions: [
            M3EButton(
              style: M3EButtonStyle.filled,
              onPressed: () {
                Navigator.of(context).pop(null);
              },
              child: Text(t('ok')),
            ).withMaterialUiTheme(ctx),
          ],
        );
      },
    );
  }
}

void showError(dynamic e, BuildContext context) {
  showMessage(e, context, isError: true);
}

String list2FriendlyString(List<String> list) {
  var isUsingEnglish = isEnglish();
  return list.length == 2
      ? '${list[0]} ${t('and')} ${list[1]}'
      : list
            .asMap()
            .entries
            .map(
              (e) =>
                  e.value +
                  (e.key == list.length - 1
                      ? ''
                      : e.key == list.length - 2
                      ? '${isUsingEnglish ? ',' : ''} and '
                      : ', '),
            )
            .join('');
}
