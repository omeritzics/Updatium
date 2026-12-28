import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:updatium/utils/dynamic_color_m3e_bridge.dart';
import 'package:updatium/custom_errors.dart';

import 'package:updatium/services/slang_converter.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:updatium/main.dart';
import 'package:updatium/pages/apps.dart';
import 'package:updatium/pages/settings.dart';
import 'package:updatium/providers/apps_provider.dart';
import 'package:updatium/providers/notifications_provider.dart';
import 'package:updatium/providers/settings_provider.dart';
import 'package:updatium/providers/source_provider.dart';
import 'package:url_launcher/url_launcher_string.dart';
import 'package:provider/provider.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:updatium/components/generated_form.dart';

// Material 3 spacing tokens
const gap8 = SizedBox(height: 8);
const gap12 = SizedBox(height: 12);
const gap16 = SizedBox(height: 16);
const gap24 = SizedBox(height: 24);
const gap32 = SizedBox(height: 32);
const gap80 = SizedBox(height: 80);

const horizontalGap8 = SizedBox(width: 8);
const horizontalGap12 = SizedBox(width: 12);
const horizontalGap16 = SizedBox(width: 16);
const horizontalGap24 = SizedBox(width: 24);

enum AppAddFlowType { none, search, url }

class AppPage extends StatefulWidget {
  const AppPage({
    super.key,
    required this.appId,
    this.flowType = AppAddFlowType.none,
  });

  final String appId;
  final AppAddFlowType flowType;

  @override
  State<AppPage> createState() => _AppPageState();
}

class _AppPageState extends State<AppPage> {
  static const _appLaunchChannel = MethodChannel(
    'io.github.omeritzics.updatium/app_launch',
  );

  AppInMemory? prevApp;
  bool updating = false;
  bool _iconRequested = false;
  Future<void>? _iconFuture;
  String? _openabilityCheckedPackageName;
  bool? _isAppOpenable;
  final _pullController = M3EPullToRefreshController();

  @override
  void dispose() {
    _pullController.dispose();
    super.dispose();
  }

  Future<void> _checkAppOpenability(String packageName) async {
    if (_openabilityCheckedPackageName == packageName) return;

    _openabilityCheckedPackageName = packageName;
    _isAppOpenable = null;
    try {
      final isOpenable =
          await _appLaunchChannel.invokeMethod<bool>('canOpenApp', {
            'packageName': packageName,
          }) ??
          false;
      if (mounted && _openabilityCheckedPackageName == packageName) {
        setState(() => _isAppOpenable = isOpenable);
      }
    } on PlatformException {
      if (mounted && _openabilityCheckedPackageName == packageName) {
        setState(() => _isAppOpenable = false);
      }
    } on MissingPluginException {
      if (mounted && _openabilityCheckedPackageName == packageName) {
        setState(() => _isAppOpenable = false);
      }
    }
  }

  Widget buildRepoRenameWarning({
    required AppInMemory? app,
    required AppsProvider appsProvider,
    required Future<void> Function(String id) onUpdate,
  }) {
    if (app?.app.hasPendingRepoRename != true) {
      return const SizedBox.shrink();
    }
    var appValue = app!;
    var pendingUrl = appValue.app.pendingRepoRenameUrl!;
    final colorScheme = ColorScheme.of(context);
    final textTheme = TextTheme.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 2,
      children: [
        Material(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(16),
              bottom: Radius.circular(4),
            ),
          ),
          color: colorScheme.surfaceContainer,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    Icons.info_outline_rounded,
                    size: 24,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('repoRenamed'.t(), style: textTheme.bodyLarge),
                        Text(
                          'repoRenamedExplanation'.t(),
                          style: textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Material(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.all(Radius.circular(4)),
          ),
          color: colorScheme.surfaceContainer,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                spacing: 12,
                children: [
                  Icon(
                    Icons.link_rounded,
                    size: 24,
                    color: colorScheme.onSurfaceVariant,
                  ),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Text('newUrl'.t(), style: textTheme.bodyLarge),
                        Text(pendingUrl, style: textTheme.bodyMedium),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Material(
          shape: const RoundedRectangleBorder(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(4),
              bottom: Radius.circular(16),
            ),
          ),
          color: colorScheme.surfaceContainer,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: 16,
                // Min tap target has a height of 48dp
                vertical: 10 - 4,
              ),
              child: Row(
                spacing: 12,
                children: [
                  Expanded(
                    child: M3EOutlinedButton(
                      onPressed: () async {
                        await appsProvider.updatePendingRepoRename(
                          appValue.app.id,
                          null,
                        );
                      },
                      child: Text('dismiss'.t()),
                    ).withMaterialUiTheme(context),
                  ),
                  Expanded(
                    child: M3EFilledButton.tonal(
                      onPressed: () async {
                        await appsProvider.acceptRepoRename(
                          appValue.app.id,
                          pendingUrl,
                        );
                        if (mounted) {
                          onUpdate(appValue.app.id);
                        }
                      },
                      child: Text('updateUrl'.t()),
                    ).withMaterialUiTheme(context),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  void initState() {
    super.initState();
    // Fetch APK file size when the app is loaded
  }

  Future<void> getUpdate(String id, {bool resetVersion = false}) async {
    var appsProvider = context.read<AppsProvider>();
    try {
      setState(() {
        updating = true;
      });
      await appsProvider.checkUpdate(id);
      if (resetVersion) {
        appsProvider.apps[id]?.app.additionalSettings['versionDetection'] =
            true;
        if (appsProvider.apps[id]?.app.installedVersion != null) {
          appsProvider.apps[id]?.app.installedVersion =
              appsProvider.apps[id]?.app.latestVersion;
        }
        appsProvider.saveApps([appsProvider.apps[id]!.app]);
      }
    } catch (err) {
      if (!mounted) return;
      showError(err, context);
    } finally {
      setState(() {
        updating = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    var appsProvider = context.watch<AppsProvider>();
    var settingsProvider = context.watch<SettingsProvider>();

    bool areDownloadsRunning = appsProvider.areDownloadsRunning();

    var sourceProvider = SourceProvider();
    AppInMemory? app = appsProvider.apps[widget.appId]?.deepCopy();
    var source = app != null
        ? sourceProvider.getSource(
            app.app.url,
            overrideSource: app.app.overrideSource,
          )
        : null;

    // Handle null app case - show loading or error
    if (app == null) {
      return Scaffold(
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (appsProvider.loadingApps)
                const CircularProgressIndicator()
              else
                Column(
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 64,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'appNotFound'.t(),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.appId,
                      style: Theme.of(context).textTheme.bodySmall,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
            ],
          ),
        ),
      );
    }
    if (app.installedInfo != null) {
      _checkAppOpenability(app.app.id);
    }
    if (!areDownloadsRunning &&
        prevApp == null &&
        settingsProvider.checkUpdateOnDetailPage) {
      prevApp = app;
      getUpdate(app.app.id);
    }
    var trackOnly = app.app.additionalSettings['trackOnly'] == true;

    bool installedVersionIsEstimate = isVersionPseudo(app.app);

    getInfoColumn() {
      String versionLines = '';
      bool installed = app.app.installedVersion != null;
      versionLines = '${'latestVersion'.t()}: ${app.app.latestVersion}';
      if (installed) {
        versionLines +=
            '\n${'installedVersion'.t()}: ${app.app.installedVersion}';
        if (installed && installedVersionIsEstimate) {
          versionLines += ' (${t('pseudoVersionInUse').toLowerCase()})';
        }
      }
      final lastUpdateCheck = app.app.lastUpdateCheck?.toLocal();
      String infoLines = t(
        'lastUpdateCheckX',
        args: [
          lastUpdateCheck == null
              ? 'never'.t()
              : lastUpdateCheck.toString().split('.').first,
        ],
      );
      if (trackOnly) {
        infoLines = '${t('xIsTrackOnly', args: ['app'.t()])}\n$infoLines';
      }
      if (installedVersionIsEstimate) {
        infoLines = '${'pseudoVersionInUse'.t()}\n$infoLines';
      }
      final about = app.app.additionalSettings['about'];
      var changeLogFn = getChangeLogFn(context, app.app);
      return Column(
        mainAxisAlignment: MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: buildRepoRenameWarning(
              app: app,
              appsProvider: appsProvider,
              onUpdate: (id) => getUpdate(id),
            ),
          ),
          gap24,
          Text(versionLines, style: Theme.of(context).textTheme.bodyLarge),
          if (app.app.releaseDate != null)
            Text(
              '${'releaseDate'.t()}: ${app.app.releaseDate!.toLocal().toString().split('.').first}',
              style: Theme.of(context).textTheme.bodyMedium,
            ),
          if (changeLogFn != null)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextButton.icon(
                  style: TextButton.styleFrom(
                    padding: EdgeInsets.symmetric(vertical: 0, horizontal: 3),
                  ),
                  onPressed: changeLogFn,
                  icon: const Icon(Icons.article_outlined, size: 18),
                  label: Text(
                    'changes'.t(),
                    style: const TextStyle(fontSize: 12),
                  ),
                ),
              ],
            ),
          gap24,
          Text(infoLines),

          /* Certificate Hashes */
          if (app.certificateHashes.isNotEmpty) gap24,
          Text(
            "${'certificateHash'.plural(app.certificateHashes.length)}:"
            "${app.hasMultipleSigners ? " (${'multipleSigners'.t()})" : ""}",
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: app.certificateHashes.map((hash) {
              return GestureDetector(
                onLongPress: () {
                  Clipboard.setData(ClipboardData(text: hash));
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('copiedToClipboard'.t())),
                  );
                },
                child: Text(hash, maxLines: 3, overflow: TextOverflow.ellipsis),
              );
            }).toList(),
          ),

          gap24,
          if (about is String && about.isNotEmpty) ...[
            gap24,
            GestureDetector(
              onLongPress: () {
                Clipboard.setData(ClipboardData(text: about));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('copiedToClipboard'.t())),
                );
              },
              child: Markdown(
                physics: NeverScrollableScrollPhysics(),
                shrinkWrap: true,
                styleSheet: MarkdownStyleSheet(
                  blockquoteDecoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.onSurface,
                  ),
                  textAlign: WrapAlignment.start,
                ),
                data: about,
                onTapLink: (text, href, title) {
                  if (href != null) {
                    launchUrlString(href, mode: LaunchMode.externalApplication);
                  }
                },
                extensionSet: md.ExtensionSet(
                  md.ExtensionSet.gitHubFlavored.blockSyntaxes,
                  [
                    md.EmojiSyntax(),
                    ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
                  ],
                ),
              ),
            ),
          ],
        ],
      );
    }

    getFullInfoColumn({bool small = false}) => Column(
      mainAxisAlignment: MainAxisAlignment.start,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Tooltip(
          message: app.app.url,
          child: Text(
            '${'trackedURL'.t()}: ${app.app.url}',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          '${'appId'.t()}: ${app.app.id}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        getInfoColumn(),
        gap24,
        CategorySelector(
          alignment: WrapAlignment.start,
          preselected: app.app.categories.toSet(),
          onSelected: (categories) {
            app.app.categories = categories;
            appsProvider.saveApps([app.app]);
          },
        ),
      ],
    );

    showAdditionalOptionsDialog() async {
      return await showDialog<Map<String, dynamic>?>(
        context: context,
        builder: (BuildContext ctx) {
          Map<String, dynamic> localValues = {};
          final expandedSections = <String, bool>{};
          final sections = (source?.groupedAppSpecificSettingFormItems ?? [])
              .map((section) {
                final filteredItems = section.items
                    .map((row) {
                      return row
                          .where(
                            (e) => e.key != 'appId',
                          ) // id is not user-editable
                          .map((e) {
                            var item = e.clone();
                            if (app.app.additionalSettings.containsKey(
                              item.key,
                            )) {
                              item.defaultValue =
                                  app.app.additionalSettings[item.key];
                            } else if (item.key == 'appName') {
                              item.defaultValue = app.app.name;
                            } else if (item.key == 'author') {
                              item.defaultValue = app.app.author;
                            } else if (item.key == 'app.url') {
                              item.defaultValue = app.app.url;
                            } else if (item.key == 'IconURL') {
                              item.defaultValue = app.app.remoteIconURL ?? '';
                            }
                            return item;
                          })
                          .toList();
                    })
                    .where((row) => row.isNotEmpty)
                    .toList();
                return AppSettingSection(
                  id: section.id,
                  title: section.title,
                  icon: section.icon,
                  items: filteredItems,
                  initiallyExpanded: section.initiallyExpanded,
                );
              })
              .where((s) => s.items.isNotEmpty)
              .toList();
          final pinnedRow = <GeneratedFormItem>[
            GeneratedFormSwitch(
              'pinned',
              label: 'pinned'.t(),
              defaultValue: app.app.pinned,
            ),
          ];
          final appDetailsIdx = sections.indexWhere(
            (s) => s.id == 'appDetails',
          );
          if (appDetailsIdx >= 0) {
            sections[appDetailsIdx] = AppSettingSection(
              id: sections[appDetailsIdx].id,
              title: sections[appDetailsIdx].title,
              icon: sections[appDetailsIdx].icon,
              items: [pinnedRow, ...sections[appDetailsIdx].items],
              initiallyExpanded: sections[appDetailsIdx].initiallyExpanded,
            );
          } else {
            sections.insert(
              0,
              AppSettingSection(
                id: 'appDetails',
                title: 'appDetails'.t(),
                icon: Icons.info_outline,
                items: [pinnedRow],
                initiallyExpanded: true,
              ),
            );
          }
          final totalCount = sections.length + 1;

          return Dialog.fullscreen(
            child: Scaffold(
              appBar: AppBar(
                leading: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.of(ctx).pop(null),
                ),
                title: Text('additionalOptions'.t()),
                actionsPadding: const EdgeInsetsDirectional.only(end: 16),
                actions: [
                  M3EFilledButton(
                    onPressed: () => Navigator.of(ctx).pop(localValues),
                    child: Text('save'.t()),
                  ),
                ],
              ),
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    gap16,
                    StatefulBuilder(
                      builder: (context, setDialogState) {
                        Widget buildSection({
                          required int index,
                          required String id,
                          required IconData icon,
                          required String title,
                          required bool initiallyExpanded,
                          required Widget child,
                        }) {
                          final isExpanded =
                              expandedSections[id] ?? initiallyExpanded;
                          return Column(
                            children: [
                              M3EExpandableSegmentedItem(
                                index: index,
                                totalCount: totalCount,
                                isExpanded: isExpanded,
                                onToggle: () {
                                  setDialogState(() {
                                    expandedSections[id] = !isExpanded;
                                  });
                                },
                                outerRadius: 24,
                                innerRadius: 4,
                                gap: 0,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                ),
                                trailingPillSize: const Size(32, 32),
                                expandMotion: M3EMotion.standardSpatialDefault,
                                collapseMotion:
                                    M3EMotion.standardSpatialDefault,
                                showTrailingPillOnlyWhenExpanded: false,
                                tapHeaderToToggle: true,
                                haptic: settingsProvider.tactileFeedbackEnabled
                                    ? M3EHapticFeedback.light
                                    : M3EHapticFeedback.none,
                                header: M3EListItem(
                                  leading: Icon(icon),
                                  minHeight: 64,
                                  headline: Text(
                                    title,
                                    style: Theme.of(context)
                                        .textTheme
                                        .titleMedium,
                                  ),
                                ),
                                children: const [],
                              ),
                              TweenAnimationBuilder<double>(
                                tween: Tween<double>(
                                  begin: isExpanded ? 1 : 0,
                                  end: isExpanded ? 1 : 0,
                                ),
                                duration: const Duration(milliseconds: 300),
                                curve: Curves.easeInOut,
                                builder: (context, progress, child) {
                                  return IgnorePointer(
                                    ignoring: !isExpanded,
                                    child: ClipRect(
                                      child: Align(
                                        alignment: Alignment.topCenter,
                                        heightFactor: progress,
                                        child: child,
                                      ),
                                    ),
                                  );
                                },
                                child: ExcludeFocus(
                                  excluding: !isExpanded,
                                  child: ExcludeSemantics(
                                    excluding: !isExpanded,
                                    child: Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 16,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .surfaceContainerLow,
                                        borderRadius: index == totalCount - 1
                                            ? const BorderRadius.vertical(
                                                bottom: Radius.circular(24),
                                              )
                                            : null,
                                      ),
                                      child: child,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        }

                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < sections.length; i++)
                              buildSection(
                                index: i,
                                id: sections[i].id,
                                icon: sections[i].icon,
                                title: sections[i].title,
                                initiallyExpanded:
                                    sections[i].initiallyExpanded,
                                child: GeneratedForm(
                                  items: sections[i].items,
                                  onValueChanges: (vals, valid, isBuilding) {
                                    localValues.addAll(vals);
                                  },
                                ),
                              ),
                            buildSection(
                              index: sections.length,
                              id: 'categories',
                              icon: Icons.category,
                              title: 'categories'.t(),
                              initiallyExpanded: false,
                              child: CategorySelector(
                                alignment: WrapAlignment.start,
                                showLabelWhenNotEmpty: false,
                                preselected: app.app.categories.toSet(),
                                addButtonEnabled:
                                    settingsProvider.categories.isEmpty,
                                onSelected: (categories) {
                                  localValues['categories'] = categories;
                                },
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      );
    }

    handleAdditionalOptionChanges(Map<String, dynamic>? values) {
      if (values != null) {
        // appName/author are overrides — handled by the generic settings
        // loop below (written into additionalSettings), NOT the raw
        // app.app.name/author fields, which get silently overwritten by
        // the source's reported values on every update check.
        if (values['pinned'] != null) {
          app.app.pinned = values['pinned'] == true;
        }
        if (values['categories'] != null) {
          app.app.categories = values['categories'] as List<String>;
        }

        // Handle additional settings
        Map<String, dynamic> originalSettings = Map.from(
          app.app.additionalSettings,
        );
        var sourceItems = source?.combinedAppSpecificSettingFormItems ?? [];
        for (var row in sourceItems) {
          for (var item in row) {
            if (values[item.key] != null) {
              app.app.additionalSettings[item.key] = values[item.key];
            }
          }
        }
        if (app.app.additionalSettings['appName'] != null &&
            (app.app.additionalSettings['appName'].toString().trim().isEmpty ||
                app.app.additionalSettings['appName'].toString().trim() ==
                    app.app.name)) {
          app.app.additionalSettings.remove('appName');
        }
        if (app.app.additionalSettings['author'] != null &&
            (app.app.additionalSettings['author'].toString().trim().isEmpty ||
                app.app.additionalSettings['author'].toString().trim() ==
                    app.app.author)) {
          app.app.additionalSettings.remove('author');
        }
        if (app.app.additionalSettings['app.url'] != null) {
          final newTrackedUrl = app.app.additionalSettings
              .remove('app.url')
              ?.toString()
              .trim();
          if (newTrackedUrl != null &&
              newTrackedUrl.isNotEmpty &&
              newTrackedUrl != app.app.url) {
            app.app.url = newTrackedUrl;
          }
        }
        if (app.app.additionalSettings['IconURL'] != null) {
          final newIconUrl = app.app.additionalSettings
              .remove('IconURL')
              ?.toString()
              .trim();
          if (newIconUrl != null && newIconUrl.isNotEmpty) {
            app.app.remoteIconURL = newIconUrl;
          } else {
            app.app.remoteIconURL = null;
          }
        }

        var versionDetectionEnabled =
            app.app.additionalSettings['versionDetection'] == true &&
            originalSettings['versionDetection'] != true;
        var releaseDateVersionEnabled =
            app.app.additionalSettings['releaseDateAsVersion'] == true &&
            originalSettings['releaseDateAsVersion'] != true;
        var releaseDateVersionDisabled =
            app.app.additionalSettings['releaseDateAsVersion'] != true &&
            originalSettings['releaseDateAsVersion'] == true;
        if (releaseDateVersionEnabled) {
          if (app.app.releaseDate != null) {
            bool isUpdated = app.app.installedVersion == app.app.latestVersion;
            app.app.latestVersion = app.app.releaseDate!.microsecondsSinceEpoch
                .toString();
            if (isUpdated) {
              app.app.installedVersion = app.app.latestVersion;
            }
          }
        } else if (releaseDateVersionDisabled) {
          app.app.installedVersion =
              app.installedInfo?.versionName ?? app.app.installedVersion;
        }
        if (versionDetectionEnabled) {
          app.app.additionalSettings['versionDetection'] = true;
          app.app.additionalSettings['releaseDateAsVersion'] = false;
        }
        appsProvider.saveApps([app.app]).then((value) {
          getUpdate(app.app.id, resetVersion: versionDetectionEnabled);
        });
      }
    }

    getInstallOrUpdateButton() {
      if (app.downloadProgress != null) {
        final isInstalling = app.downloadProgress! < 0;
        (app.downloadProgress! / 100).clamp(0.0, 1.0);
        return FloatingActionButton.extended(
          onPressed: app.isCancelling
              ? null
              : () async {
                  if (!context.mounted) return;
                  final shouldCancel = await showDialog<bool>(
                    context: context,
                    builder: (BuildContext ctx) {
                      return AlertDialog(
                        title: Text('cancelDownload'.t()),
                        content: Text('cancelDownloadPrompt'.t()),
                        actions: [
                          M3EOutlinedButton(
                            onPressed: () => Navigator.pop(ctx, false),
                            child: Text('no'.t()),
                          ),
                          M3EOutlinedButton(
                            onPressed: () => Navigator.pop(ctx, true),
                            child: Text('yes'.t()),
                          ),
                        ],
                      );
                    },
                  );
                  if (shouldCancel == true) {
                    final ap = context.read<AppsProvider>();
                    ap.cancelDownload(app.app.id);
                    final np = context.read<NotificationsProvider>();
                    final notifId = DownloadNotification(
                      app.app.finalName,
                      0,
                    ).id;
                    np.cancel(notifId);
                  }
                },
          icon: Icon(Icons.close),
          label: Text(
            app.isCancelling
                ? 'cancelling'.t()
                : isInstalling
                ? 'installing'.t()
                : '${'downloading'.t()} (${app.downloadProgress!.toInt()}%)',
          ),
        );
      }

      final canInstallOrUpdate =
          !updating &&
          (app.app.installedVersion == null ||
              app.app.installedVersion != app.app.latestVersion) &&
          !areDownloadsRunning;

      if (!canInstallOrUpdate) {
        if (_isAppOpenable != true) return null;
        return FloatingActionButton.extended(
          onPressed: () => pm.openApp(app.app.id),
          icon: const Icon(Icons.open_in_new),
          label: Text('open'.t()),
        );
      }

      return FloatingActionButton.extended(
        onPressed: () async {
          try {
            var successMessage = app.app.installedVersion == null
                ? 'installed'.t()
                : 'appsUpdated'.t();
            settingsProvider.heavyImpact();
            var res = await appsProvider.downloadAndInstallLatestApps([
              app.app.id,
            ], globalNavigatorKey.currentContext);
            if (!mounted) return;
            if (res.isNotEmpty && !trackOnly) {
              showMessage(successMessage, context);
            }
            if (res.isNotEmpty) {
              Navigator.of(context).pop();
            }
            if (res.isNotEmpty) {
              // ignore: use_build_context_synchronously
              var np = context.read<NotificationsProvider>();
              np.cancel(UpdateNotification([]).id);
              np.cancel(
                SilentUpdateAttemptNotification([], id: res[0].hashCode).id,
              );
            }
          } catch (e) {
            if (!mounted) return;
            showError(e, context);
          }
        },
        icon: Icon(
          app.app.installedVersion == null
              ? !trackOnly
                    ? Icons.download
                    : Icons.check
              : !trackOnly
              ? Icons.update
              : Icons.check,
        ),
        label: Text(
          app.app.installedVersion == null
              ? !trackOnly
                    ? 'install'.t()
                    : 'markInstalled'.t()
              : !trackOnly
              ? 'update'.t()
              : 'markUpdated'.t(),
        ),
      );
    }

    final fab = getInstallOrUpdateButton();

    return Scaffold(
      body: Stack(
        children: [
          NestedScrollView(
            headerSliverBuilder: (context, innerBoxIsScrolled) => [
              SliverAppBar.large(
                pinned: true,
                leading: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: () => Navigator.of(context).pop(),
                ),
                title: Row(
                  children: [
                    Stack(
                      children: [
                        SizedBox(
                          height: 64,
                          width: 64,
                          child: Center(
                            child: AnimatedContainer(
                              key: ValueKey('${app.app.id}_icon_size'),
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeInOut,
                              height: app.downloadProgress != null ? 32 : 56,
                              width: app.downloadProgress != null ? 32 : 56,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Consumer<AppsProvider>(
                                  builder: (ctx, appsProvider, child) {
                                    if (app.icon != null) {
                                      return Image.memory(
                                        app.icon!,
                                        gaplessPlayback: true,
                                        errorBuilder:
                                            (context, error, stackTrace) {
                                              return _buildFallbackIcon();
                                            },
                                      );
                                    }

                                    // Load icon asynchronously if not available
                                    if (!_iconRequested) {
                                      _iconRequested = true;
                                      _iconFuture = appsProvider.updateAppIcon(
                                        app.app.id,
                                      );
                                    }
                                    return FutureBuilder(
                                      future: _iconFuture,
                                      builder: (ctx, snapshot) {
                                        final updatedAppInMemory =
                                            appsProvider.apps[app.app.id];

                                        if (updatedAppInMemory?.icon != null) {
                                          return Image.memory(
                                            updatedAppInMemory!.icon!,
                                            gaplessPlayback: true,
                                            errorBuilder:
                                                (context, error, stackTrace) {
                                                  return _buildFallbackIcon();
                                                },
                                          );
                                        }

                                        // Show fallback while loading or if failed
                                        return _buildFallbackIcon();
                                      },
                                    );
                                  },
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (app.downloadProgress != null)
                          Positioned.fill(
                            child: TweenAnimationBuilder<double>(
                              key: ValueKey('${app.app.id}_download_progress'),
                              tween: Tween<double>(
                                begin: 0,
                                end: (app.downloadProgress! / 100).clamp(
                                  0.0,
                                  1.0,
                                ),
                              ),
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeInOut,
                              builder: (context, animatedProgress, _) {
                                return CircularProgressIndicator(
                                  value:
                                      app.downloadProgress! < 0 ||
                                          app.isCancelling
                                      ? null
                                      : animatedProgress,
                                  strokeWidth: 3,
                                  backgroundColor: Theme.of(context)
                                      .colorScheme
                                      .surface,
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                    horizontalGap16,
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(app.name),
                          Text(
                            t('byX', args: [app.author]),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
            body: M3EPullToRefreshIndicator(
              controller: _pullController,
              shapes: const [Shapes.softBurst, Shapes.sunny, Shapes.pill],
              triggerDistance: 110.00,
              indicatorHeight: 64.00,
              dragResistance: 0.50,
              maxDragMultiplier: 2.00,
              edgeOffset: 0.00,
              springMotion: M3EMotion.expressiveSpatialDefault,
              hapticFeedback: settingsProvider.tactileFeedbackEnabled
                  ? M3EHapticFeedback.medium
                  : M3EHapticFeedback.none,
              onRefresh: () async {
                await getUpdate(app.app.id);
              },
              style: M3EPullToRefreshStyle(
                containerColor: Theme.of(context).colorScheme.primaryContainer,
                indicatorColor: Theme.of(context)
                    .colorScheme
                    .onPrimaryContainer,
                size: 56.00,
                padding: const EdgeInsets.all(8.00),
                elevation: 2.00,
                borderRadius: BorderRadius.circular(28.00),
                triggerDistance: 110.00,
                indicatorHeight: 64.00,
                springMotion: const M3EMotion.custom(
                  stiffness: 380.00,
                  damping: 0.80,
                ),
                hapticFeedback: settingsProvider.tactileFeedbackEnabled
                    ? M3EHapticFeedback.medium
                    : M3EHapticFeedback.none,
                dragResistance: 0.50,
                maxDragMultiplier: 2.00,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: CustomScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  slivers: [
                    SliverToBoxAdapter(
                      child: Column(
                        children: [
                          getFullInfoColumn(),
                          if (app.downloadProgress != null)
                            Padding(
                              padding: const EdgeInsetsDirectional.only(
                                bottom: 32,
                              ),
                            ),
                          // Extra bottom padding to clear the docked toolbar and FAB
                          const SizedBox(height: 160),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: settingsProvider.isTV ? 0 : 16,
            right: settingsProvider.isTV ? 0 : 16,
            bottom: settingsProvider.isTV ? 0 : 42,
            child: Builder(
              builder: (context) {
                final toolbarActions = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!updating &&
                        source != null &&
                        source.combinedAppSpecificSettingFormItems.isNotEmpty)
                      IconButton(
                        tooltip: 'additionalOptions'.t(),
                        onPressed: () {
                          showAdditionalOptionsDialog().then(
                            handleAdditionalOptionChanges,
                          );
                        },
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.edit, size: 24),
                      ),
                    if (!updating &&
                        (app.app.apkUrls.isNotEmpty == true ||
                            app.app.otherAssetUrls.isNotEmpty == true))
                      IconButton(
                        tooltip: t(
                          'downloadX',
                          args: [lowerCaseIfEnglish('releaseAsset'.t())],
                        ),
                        onPressed: () async {
                          try {
                            if (!mounted) return;
                            await appsProvider.downloadAppAssets([
                              app.app.id,
                            ], context);
                          } catch (e) {
                            if (!mounted) return;
                            showError(e, context);
                          }
                        },
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.archive, size: 24),
                      ),
                    IconButton(
                      tooltip: 'remove'.t(),
                      onPressed: () async {
                        if (!mounted) return;
                        final removedApps = await appsProvider
                            .removeAppsWithModal(context, [app.app]);
                        if (removedApps != null && removedApps.isNotEmpty) {
                          if (mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text('appRemoved'.t()),
                                action: SnackBarAction(
                                  label: 'undo'.t(),
                                  onPressed: () {
                                    appsProvider.undoRestoreApps(removedApps);
                                  },
                                ),
                              ),
                            );
                            Navigator.of(context)
                                .popUntil((route) => route.isFirst);
                          }
                        }
                      },
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.delete, size: 24),
                    ),
                  ],
                );
                final toolbar = settingsProvider.isTV
                    ? toolbarActions
                    : M3EHorizontalFloatingToolbar(
                        expanded: true,
                        content: toolbarActions,
                        decoration: m3eToolbarDecoration(context),
                      );
                final content = Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    toolbar,
                    if (fab != null) ...[const SizedBox(width: 8), fab],
                  ],
                );
                if (settingsProvider.isTV) {
                  return BottomAppBar(child: Center(child: content));
                }

                return Align(
                  alignment: fab != null
                      ? AlignmentDirectional.bottomEnd
                      : Alignment.center,
                  child: content,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFallbackIcon() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Transform(
          alignment: Alignment.center,
          transform: Matrix4.rotationZ(0.31),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Image(
              image: const AssetImage('assets/graphics/icon_small.png'),
              color: Theme.of(context).brightness == Brightness.dark
                  ? preserveTransparency(Colors.white, 0.4)
                  : preserveTransparency(Colors.white, 0.3),
              colorBlendMode: BlendMode.modulate,
              gaplessPlayback: true,
            ),
          ),
        ),
      ],
    );
  }
}
