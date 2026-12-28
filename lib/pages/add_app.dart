import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:m3e_core/m3e_core.dart';
import 'package:updatium/utils/dynamic_color_m3e_bridge.dart';
import 'package:confetti/confetti.dart';
import 'package:updatium/components/generated_form.dart';
import 'package:updatium/custom_errors.dart';
import 'package:updatium/main.dart';
import 'package:updatium/pages/app.dart';
import 'package:updatium/pages/import_export.dart';
import 'package:updatium/pages/settings.dart';
import 'package:updatium/providers/apps_provider.dart';
import 'package:updatium/providers/notifications_provider.dart';
import 'package:updatium/providers/settings_provider.dart';
import 'package:updatium/providers/source_provider.dart';
import 'package:updatium/providers/logs_provider.dart';
import 'package:provider/provider.dart';
import 'package:android_package_manager/android_package_manager.dart'
    hide LaunchMode;
import 'package:updatium/services/slang_converter.dart';
import 'package:url_launcher/url_launcher_string.dart';

// Material 3 spacing tokens
const gap8 = SizedBox(height: 8);
const gap12 = SizedBox(height: 12);
const gap16 = SizedBox(height: 16);
const gap24 = SizedBox(height: 24);
const gap32 = SizedBox(height: 32);

const horizontalGap8 = SizedBox(width: 8);
const horizontalGap12 = SizedBox(width: 12);
const horizontalGap16 = SizedBox(width: 16);
const horizontalGap24 = SizedBox(width: 24);

class AddAppPage extends StatefulWidget {
  const AddAppPage({super.key});

  @override
  State<AddAppPage> createState() => AddAppPageState();
}

class AddAppPageState extends State<AddAppPage> {
  // bool gettingAppInfo;
  bool searching = false;
  String userInput = '';
  String searchQuery = '';
  int searchBarKey = 0;
  String? pickedSourceOverride;
  AppSource? pickedSource;
  int urlInputKey = 0;
  SourceProvider sourceProvider = SourceProvider();
  final TextEditingController _sourceOverrideController =
      TextEditingController();

  SettingsProvider get settingsProvider => context.read<SettingsProvider>();

  @override
  void dispose() {
    _sourceOverrideController.dispose();
    super.dispose();
  }

  void changeUserInput(
    String input,
    bool valid,
    bool isBuilding, {
    bool updateUrlInput = false,
    String? overrideSource,
  }) {
    userInput = input;
    if (!isBuilding) {
      setState(() {
        if (overrideSource != null) {
          pickedSourceOverride = overrideSource;
        }
        if (updateUrlInput) {
          urlInputKey++;
        }
        AppSource? source;
        if (valid) {
          try {
            source = sourceProvider.getSource(
              userInput,
              overrideSource: pickedSourceOverride,
            );
          } catch (e) {
            // Ignore errors while typing
          }
        }
        if (pickedSource == null ||
            pickedSource?.runtimeType != source?.runtimeType) {
          pickedSource = source;
          pickedSource?.runOnAddAppInputChange(userInput);
          var additionalSettings = source != null
              ? getDefaultValuesFromFormItems(
                  source.combinedAppSpecificSettingFormItems,
                )
              : {};
          var sp = settingsProvider;
          if (sp.includePrereleasesByDefault) {
            additionalSettings['includePrereleases'] = true;
          }
          if (sp.shizukuPretendToBeGooglePlay) {
            additionalSettings['shizukuPretendToBeGooglePlay'] = true;
          }
          var _ = source != null
              ? !sourceProvider.ifRequiredAppSpecificSettingsExist(source)
              : true;
          var _ = true;
        }
      });
    }
  }

  void linkFn(String input) {
    try {
      if (input.isEmpty) {
        throw UnsupportedURLError();
      }
      sourceProvider.getSource(input);
      changeUserInput(input, true, false, updateUrlInput: true);
    } catch (e) {
      showError(e, context);
    }
  }

  bool shouldShowSearchBar() =>
      sourceProvider.sources.where((e) => e.canSearch).isNotEmpty &&
      pickedSource == null &&
      userInput.isEmpty;

  Widget getUrlInputRow() => Row(
    children: [
      Expanded(
        child: GeneratedForm(
          key: Key(urlInputKey.toString()),
          filled: false,
          items: [
            [
              GeneratedFormTextField(
                'appSourceURL',
                label: 'appSourceURL'.t(),
                defaultValue: userInput,
                required: false,
                additionalValidators: [
                  (value) {
                    try {
                      sourceProvider
                          .getSource(
                            value ?? '',
                            overrideSource: pickedSourceOverride,
                          )
                          .standardizeUrl(value ?? '');
                    } catch (e) {
                      return e is String
                          ? e
                          : e is UpdatiumError
                          ? e.toString()
                          : 'error'.t();
                    }
                    return null;
                  },
                ],
              ),
            ],
          ],
          onValueChanges: (values, valid, isBuilding) {
            changeUserInput(values['appSourceURL']!, valid, isBuilding);
          },
        ),
      ),
      horizontalGap16,
      M3EFilledButton.tonal(
        onPressed: pickedSource == null
            ? null
            : () {
                settingsProvider.selectionClick();
                showDialog(
                  context: context,
                  builder: (context) => AddAppConfirmationPage(
                    initialUrl: userInput,
                    initialSourceOverride: pickedSourceOverride,
                  ),
                );
              },
        child: Text('continue'.t()),
      ).withMaterialUiTheme(context),
    ],
  );

  Widget getSearchBarRow() => Row(
    children: [
      Expanded(
        child: GeneratedForm(
          key: Key(searchBarKey.toString()),
          filled: false,
          items: [
            [
              GeneratedFormTextField(
                'searchSomeSources',
                label: 'searchSomeSourcesLabel'.t(),
                required: false,
                defaultValue: searchQuery,
              ),
            ],
          ],
          onValueChanges: (values, valid, isBuilding) {
            if (values.isNotEmpty && valid && !isBuilding) {
              setState(() {
                searchQuery = values['searchSomeSources']!.trim();
              });
            }
          },
        ),
      ),
      horizontalGap16,
      searching
          ? M3ELoadingIndicator(color: Theme.of(context).colorScheme.primary)
          : M3EFilledButton.tonal(
              onPressed: searchQuery.isEmpty || searching
                  ? null
                  : () {
                      runSearch();
                    },
              child: Text('search'.t()),
            ).withMaterialUiTheme(context),
    ],
  );

  Widget getHTMLSourceOverrideDropdown() => SourceOverrideDropdown(
    selectedOverride: pickedSourceOverride,
    pickedSource: pickedSource,
    onSelectionChanged: (selection) {
      setState(() {
        pickedSourceOverride = selection;
      });
      changeUserInput(userInput, true, false);
    },
    controller: _sourceOverrideController,
  );

  Widget getSourcesListWidget() => Wrap(
    spacing: 8,
    runSpacing: 4,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      TextButton.icon(
        style: TextButton.styleFrom(
          padding: EdgeInsets.symmetric(vertical: 0, horizontal: 3),
        ),
        onPressed: () {
          showDialog(
            context: context,
            builder: (BuildContext ctx) {
              final sources = sourceProvider.sources;
              final searchableSources = sources
                  .where((source) => source.canSearch)
                  .toList();
              final officialSources = sources
                  .where((source) => !source.canSearch && source.isOfficial)
                  .toList();
              final orderedOfficialSources = [
                ...officialSources.where((source) => source.isOpenSource),
                ...officialSources.where((source) => !source.isOpenSource),
              ];
              final otherSources = sources
                  .where((source) => !source.canSearch && !source.isOfficial)
                  .toList();

              Widget sourceGroup(String title, List<AppSource> sources) =>
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Theme.of(ctx).textTheme.titleSmall),
                      gap8,
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: sources.map((source) {
                          final label = Text(source.name);
                          if (source.hosts.isEmpty) {
                            return Chip(label: label);
                          }
                          return ActionChip(
                            label: label,
                            onPressed: () {
                              launchUrlString(
                                'https://${source.hosts[0]}',
                                mode: LaunchMode.externalApplication,
                              );
                            },
                          );
                        }).toList(),
                      ),
                    ],
                  );

              return AlertDialog(
                scrollable: true,
                contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
                title: Text('supportedSources'.t()),
                content: SizedBox(
                  width: double.maxFinite,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (searchableSources.isNotEmpty) ...[
                        sourceGroup('searchableSources'.t(), searchableSources),
                        gap12,
                      ],
                      if (orderedOfficialSources.isNotEmpty) ...[
                        sourceGroup(
                          'officialAppSources'.t(),
                          orderedOfficialSources,
                        ),
                        gap12,
                      ],
                      if (otherSources.isNotEmpty)
                        sourceGroup('otherSources'.t(), otherSources),
                      gap12,
                      Text(
                        'note'.t(),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 4),
                      Text(t('selfHostedNote', args: ['overrideSource'.t()])),
                    ],
                  ),
                ),
                actions: [
                  M3EFilledButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: Text('ok'.t()),
                  ).withMaterialUiTheme(ctx),
                ],
              );
            },
          );
        },
        icon: const Icon(Icons.info_outline, size: 18),
        label: Text('supportedSources'.t()),
      ),
      TextButton.icon(
        style: TextButton.styleFrom(
          padding: EdgeInsets.symmetric(vertical: 0, horizontal: 3),
        ),
        icon: const Icon(Icons.apps, size: 18),
        label: Text('installedApps'.t()),
        onPressed: () async {
          setState(() {
            searching = true;
          });
          final installedApps = await getAllInstalledInfo();
          setState(() {
            searching = false;
          });
          if (!mounted) return;

          final addedAppIds = context.read<AppsProvider>().apps.keys.toSet();

          final selectedPackageName = await showDialog<String>(
            context: context,
            builder: (BuildContext ctx) => InstalledAppsDialog(
              installedApps: installedApps,
              addedAppIds: addedAppIds,
            ),
          );

          if (selectedPackageName != null) {
            setState(() {
              searchQuery = (selectedPackageName.contains('.'))
                  ? selectedPackageName.split('.').last
                  : selectedPackageName;
              userInput = '';
              pickedSource = null;
              pickedSourceOverride = null;
              searchBarKey++;
            });
          }
        },
      ),
    ],
  );

  Future<void> runSearch({bool filtered = true}) async {
    setState(() {
      searching = true;
    });
    var sourceStrings = <String, List<String>>{};
    sourceProvider.sources.where((e) => e.canSearch).forEach((s) {
      sourceStrings[s.name] = [s.name];
    });
    SettingsProvider settingsProvider = context.read<SettingsProvider>();
    try {
      var searchSources =
          await showDialog<List<String>?>(
            context: context,
            builder: (BuildContext ctx) {
              return SelectionModal(
                title: t('selectX', args: ['source'.plural(2).toLowerCase()]),
                entries: sourceStrings,
                selectedByDefault: true,
                onlyOneSelectionAllowed: false,
                deselectThese: settingsProvider.searchDeselected,
              );
            },
          ) ??
          [];
      if (searchSources.isNotEmpty) {
        settingsProvider.searchDeselected = sourceStrings.keys
            .where((s) => !searchSources.contains(s))
            .toList();
        List<MapEntry<String, Map<String, List<String>>>> results =
            (await Future.wait<MapEntry<String, Map<String, List<String>>>?>(
                  sourceProvider.sources
                      .where((e) => searchSources.contains(e.name))
                      .map((e) async {
                        try {
                          Map<String, dynamic>? querySettings = {};
                          if (e.includeAdditionalOptsInMainSearch) {
                            querySettings =
                                await showDialog<Map<String, dynamic>?>(
                                  context: context,
                                  builder: (BuildContext ctx) {
                                    Map<String, dynamic> localValues = {};
                                    return AlertDialog(
                                      scrollable: true,
                                      contentPadding: const EdgeInsets.fromLTRB(
                                        24,
                                        16,
                                        24,
                                        16,
                                      ),
                                      title: Text(t('searchX', args: [e.name])),
                                      content: SizedBox(
                                        width: double.maxFinite,
                                        child: GeneratedForm(
                                          items: [
                                            ...e.searchQuerySettingFormItems
                                                .map((e) => [e]),
                                            [
                                              GeneratedFormTextField(
                                                'url',
                                                label: e.hosts.isNotEmpty
                                                    ? 'overrideSource'.t()
                                                    : plural(
                                                        'url',
                                                        1,
                                                      ).substring(2),
                                                defaultValue: e.hosts.isNotEmpty
                                                    ? e.hosts[0]
                                                    : '',
                                              ),
                                            ],
                                          ],
                                          onValueChanges:
                                              (vals, valid, isBuilding) {
                                                localValues = vals;
                                              },
                                        ),
                                      ),
                                      actions: [
                                        M3EOutlinedButton(
                                          onPressed: () =>
                                              Navigator.of(ctx).pop(null),
                                          child: Text('cancel'.t()),
                                        ),
                                        M3EFilledButton(
                                          onPressed: () =>
                                              Navigator.of(ctx)
                                                  .pop(localValues),
                                          child: Text('ok'.t()),
                                        ).withMaterialUiTheme(ctx),
                                      ],
                                    );
                                  },
                                );
                          }
                          if (!mounted) return null;
                          return MapEntry(
                            e.runtimeType.toString(),
                            await e.search(
                              searchQuery,
                              querySettings: querySettings ?? {},
                            ),
                          );
                        } catch (err) {
                          if (err is CredsNeededError) {
                            err.unexpected = true;
                            if (!mounted) return null;
                            showError(err, context);
                          } else {
                            LogsProvider().add(
                              'Search error for ${e.name}: ${err.toString()}',
                              level: LogLevels.error,
                            );
                          }
                          return null;
                        }
                      }),
                ))
                .whereType<MapEntry<String, Map<String, List<String>>>>()
                .toList();

        // Interleave results instead of simple reduce
        Map<String, MapEntry<String, List<String>>> res = {};
        var si = 0;
        var done = false;
        while (!done) {
          done = true;
          for (var r in results) {
            var sourceName = r.key;
            if (r.value.length > si) {
              done = false;
              var singleRes = r.value.entries.elementAt(si);
              res[singleRes.key] = MapEntry(sourceName, singleRes.value);
            }
          }
          si++;
        }
        if (res.isEmpty) {
          throw UpdatiumError('noResults'.t());
        }
        List<String>? selectedUrls = res.isEmpty
            ? []
            : await showDialog<List<String>?>(
                context: context,
                builder: (BuildContext ctx) {
                  return SelectionModal(
                    entries: res.map((k, v) => MapEntry(k, v.value)),
                    selectedByDefault: false,
                    onlyOneSelectionAllowed: true,
                    showPickDifferentSources: true,
                  );
                },
              );
        if (!mounted) return;
        if (selectedUrls != null &&
            selectedUrls.length == 1 &&
            selectedUrls[0] == SelectionModal.pickSourcesSentinel) {
          await runSearch();
          return;
        }
        if (selectedUrls != null && selectedUrls.isNotEmpty) {
          var sourceName = res[selectedUrls[0]]?.key;
          changeUserInput(
            selectedUrls[0],
            true,
            false,
            updateUrlInput: true,
            overrideSource: sourceName,
          );
          if (!mounted) return;
          showDialog(
            context: context,
            builder: (context) => AddAppConfirmationPage(
              initialUrl: selectedUrls[0],
              initialSourceOverride: sourceName,
              cameFromSearch: true,
            ),
          );
        }
      }
    } catch (e) {
      if (!mounted) return;
      showError(e, context);
    } finally {
      setState(() {
        searching = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: CustomScrollView(
        slivers: <Widget>[
          SliverAppBar.medium(
            pinned: true,
            title: Text('addApp'.t()),
            bottom:
                (pickedSource != null || searching || searchQuery.isNotEmpty)
                ? PreferredSize(
                    preferredSize: const Size.fromHeight(8),
                    child: Padding(padding: const EdgeInsets.only(top: 4)),
                  )
                : null,
          ),
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  getUrlInputRow(),
                  gap16,
                  if (pickedSource != null) getHTMLSourceOverrideDropdown(),
                  if (shouldShowSearchBar()) getSearchBarRow(),
                  if (pickedSource == null) ...[gap12, getSourcesListWidget()],
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        icon: const Icon(Icons.import_export_outlined),
        label: Text('importExport'.t()),
        onPressed: () {
          context.read<SettingsProvider>().selectionClick();
          Navigator.push(
            context,
            MaterialPageRoute(builder: (context) => const ImportExportPage()),
          );
        },
      ),
    );
  }
}

class AddAppConfirmationPage extends StatefulWidget {
  final String? initialUrl;
  final String? initialSourceOverride;
  final bool cameFromSearch;

  const AddAppConfirmationPage({
    super.key,
    this.initialUrl,
    this.initialSourceOverride,
    this.cameFromSearch = false,
  });

  @override
  State<AddAppConfirmationPage> createState() => AddAppConfirmationPageState();
}

class AddAppConfirmationPageState extends State<AddAppConfirmationPage> {
  bool gettingAppInfo = false;
  bool prefilling = false;
  bool cameFromSearch = false;

  late ConfettiController _confettiController;
  Future<String?>? _sourceNoteFuture;

  int prefillVersion = 0;

  String userInput = '';
  String? pickedSourceOverride;
  AppSource? pickedSource;
  Map<String, dynamic> additionalSettings = {};
  bool additionalSettingsValid = true;
  final Map<String, bool> _expandedSections = {};
  final Map<String, bool> _sectionValidity = {};
  bool inferAppIdIfOptional = true;
  List<String> pickedCategories = [];
  SourceProvider sourceProvider = SourceProvider();
  final TextEditingController _sourceOverrideController =
      TextEditingController();

  @override
  void initState() {
    super.initState();
    _confettiController = ConfettiController(
      duration: const Duration(seconds: 2),
    );
    userInput = widget.initialUrl ?? '';
    pickedSourceOverride = widget.initialSourceOverride;
    cameFromSearch = widget.cameFromSearch;
    if (userInput.isNotEmpty) {
      try {
        pickedSource = sourceProvider.getSource(
          userInput,
          overrideSource: pickedSourceOverride,
        );
        additionalSettings = pickedSource != null
            ? getDefaultValuesFromFormItems(
                pickedSource!.combinedAppSpecificSettingFormItems,
              )
            : {};
        additionalSettings['trackedURL'] = userInput;
        additionalSettingsValid = pickedSource != null
            ? !sourceProvider.ifRequiredAppSpecificSettingsExist(pickedSource!)
            : true;
      } catch (e) {
        // Ignore errors during initialization
      }
      prefillAppInfo();
      _updateSourceNoteFuture();
    }
  }

  void _updateSourceNoteFuture() {
    setState(() {
      _sourceNoteFuture = pickedSource?.getSourceNote();
    });
  }

  Future<void> prefillAppInfo() async {
    if (userInput.isEmpty || pickedSource == null) return;
    prefilling = true;
    try {
      App app = await sourceProvider.getApp(
        pickedSource!,
        userInput.trim(),
        additionalSettings,
        trackOnlyOverride: false,
        sourceIsOverriden: pickedSourceOverride != null,
        inferAppIdIfOptional: inferAppIdIfOptional,
      );
      if (mounted) {
        setState(() {
          additionalSettings = Map.from(app.additionalSettings);
          additionalSettings['appName'] =
              additionalSettings['appName']?.toString().trim().isNotEmpty ==
                  true
              ? additionalSettings['appName']
              : app.name;
          additionalSettings['author'] =
              additionalSettings['author']?.toString().trim().isNotEmpty == true
              ? additionalSettings['author']
              : app.author;
          additionalSettings['app.url'] =
              additionalSettings['app.url']?.toString().trim().isNotEmpty ==
                  true
              ? additionalSettings['app.url']
              : app.url;
          prefillVersion++;
        });
      }
    } catch (e) {
      // Ignore errors during pre-filling
    } finally {
      if (mounted) setState(() => prefilling = false);
    }
  }

  static Future<String?> confirmAndRenameDuplicate(
    BuildContext context,
    App app,
  ) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('appAlreadyAdded'.t()),
        content: Text('appAlreadyAddedPrompt'.t()),
        actions: [
          M3EOutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text('cancel'.t()),
          ),
          M3EFilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text('yes'.t()),
          ).withMaterialUiTheme(ctx),
        ],
      ),
    );
    if (sure != true || !context.mounted) return null;
    final taken = context
        .read<AppsProvider>()
        .apps
        .values
        .map((e) => e.name.toLowerCase())
        .toSet();
    var suggestion = app.finalName;
    for (var i = 2; taken.contains(suggestion.toLowerCase()); i++) {
      suggestion = '${app.finalName} ($i)';
    }
    final controller = TextEditingController(text: suggestion);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('enterNewName'.t()),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: InputDecoration(labelText: 'appName'.t()),
        ),
        actionsPadding: const EdgeInsetsDirectional.only(end: 16),
        actions: [
          M3EOutlinedButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: Text('cancel'.t()),
          ),
          M3EFilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: Text('ok'.t()),
          ).withMaterialUiTheme(ctx),
        ],
      ),
    );
    controller.dispose();
    return (newName == null || newName.isEmpty) ? null : newName;
  }

  @override
  void dispose() {
    _confettiController.dispose();
    _sourceOverrideController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    AppsProvider appsProvider = context.read<AppsProvider>();
    SettingsProvider settingsProvider = context.watch<SettingsProvider>();
    NotificationsProvider notificationsProvider = context
        .read<NotificationsProvider>();

    Future<bool> getTrackOnlyConfirmationIfNeeded(
      bool userPickedTrackOnly, {
      bool ignoreHideSetting = false,
    }) async {
      var useTrackOnly = userPickedTrackOnly || pickedSource!.enforceTrackOnly;
      if (useTrackOnly &&
          (!settingsProvider.hideTrackOnlyWarning || ignoreHideSetting)) {
        var values = await showDialog<Map<String, dynamic>?>(
          context: context,
          builder: (BuildContext ctx) {
            Map<String, dynamic> localValues = {'hide': false};
            return AlertDialog(
              scrollable: true,
              contentPadding: const EdgeInsets.fromLTRB(24, 16, 24, 16),
              title: Text(t('xIsTrackOnly', args: ['app'.t()])),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${'youPickedTrackOnly'.t()}\n\n${'trackOnlyAppDescription'.t()}',
                  ),
                  gap16,
                  GeneratedForm(
                    items: [
                      [GeneratedFormSwitch('hide', label: 'dontShowAgain'.t())],
                    ],
                    onValueChanges: (vals, valid, isBuilding) {
                      localValues = vals;
                    },
                  ),
                ],
              ),
              actions: [
                M3EOutlinedButton(
                  onPressed: () => Navigator.of(ctx).pop(null),
                  child: Text('cancel'.t()),
                ),
                M3EFilledButton(
                  onPressed: () => Navigator.of(ctx).pop(localValues),
                  child: Text('ok'.t()),
                ).withMaterialUiTheme(ctx),
              ],
            );
          },
        );
        if (values != null) {
          settingsProvider.hideTrackOnlyWarning = values['hide'] == true;
        }
        return useTrackOnly && values != null;
      } else {
        return true;
      }
    }

    getReleaseDateAsVersionConfirmationIfNeeded(
      bool userPickedTrackOnly,
    ) async {
      return (!(additionalSettings['releaseDateAsVersion'] == true &&
          await showDialog(
                context: context,
                builder: (BuildContext ctx) {
                  return AlertDialog(
                    title: Text('releaseDateAsVersion'.t()),
                    content: Text('releaseDateAsVersionExplanation'.t()),
                    actions: [
                      M3EOutlinedButton(
                        onPressed: () => Navigator.of(ctx).pop(null),
                        child: Text('cancel'.t()),
                      ),
                      M3EFilledButton(
                        onPressed: () => Navigator.of(ctx).pop(true),
                        child: Text('ok'.t()),
                      ).withMaterialUiTheme(ctx),
                    ],
                  );
                },
              ) ==
              null));
    }

    addApp() async {
      setState(() {
        gettingAppInfo = true;
      });
      try {
        var userPickedTrackOnly = additionalSettings['trackOnly'] == true;
        App? app;
        if ((await getTrackOnlyConfirmationIfNeeded(userPickedTrackOnly)) &&
            (await getReleaseDateAsVersionConfirmationIfNeeded(
              userPickedTrackOnly,
            ))) {
          var trackOnly = userPickedTrackOnly;
          app = await sourceProvider.getApp(
            pickedSource!,
            userInput.trim(),
            additionalSettings,
            trackOnlyOverride: trackOnly,
            sourceIsOverriden: pickedSourceOverride != null,
            inferAppIdIfOptional: inferAppIdIfOptional,
          );
          // Only download the APK here if you need to for the package ID
          if (isTempId(app) && app.additionalSettings['trackOnly'] != true) {
            if (!mounted) return;
            if (!mounted) return;
            var apkUrl = await appsProvider.confirmAppFileUrl(
              app,
              context,
              false,
              progressIndicatorStep: cameFromSearch ? 3 : 2,
              progressIndicatorTotal: cameFromSearch ? 3 : 2,
            );

            if (apkUrl == null) {
              throw UpdatiumError('cancelled'.t());
            }
            app.preferredApkIndex = app.apkUrls
                .map((e) => e.value)
                .toList()
                .indexOf(apkUrl.value);
            if (!mounted) return;
            var downloadedArtifact = await appsProvider.downloadApp(
              app,
              globalNavigatorKey.currentContext,
              notificationsProvider: notificationsProvider,
            );
            if (downloadedArtifact == null) return;
            DownloadedApk? downloadedFile;
            DownloadedDir? downloadedDir;
            if (downloadedArtifact is DownloadedApk) {
              downloadedFile = downloadedArtifact;
            } else {
              downloadedDir = downloadedArtifact as DownloadedDir;
            }
            app.id = downloadedFile?.appId ?? downloadedDir!.appId;
          }
          if (appsProvider.apps.containsKey(app.id)) {
            // Already tracked: confirm, then keep a renamed track-only copy
            if (!mounted) return;
            final newName = await confirmAndRenameDuplicate(context, app);
            if (newName == null) return;
            app.additionalSettings['appName'] = newName;
            app.additionalSettings['trackOnly'] = true;
          }
          if (app.additionalSettings['trackOnly'] == true ||
              app.additionalSettings['versionDetection'] != true) {
            app.installedVersion = app.latestVersion;
          }
          app.categories = pickedCategories;
          await appsProvider.saveApps([app], onlyIfExists: false);

          if (pickedSource?.isOpenSource == true &&
              settingsProvider.showConfetti) {
            _confettiController.play();
          }
        }
        if (app != null) {
          Future.delayed(const Duration(milliseconds: 800), () {
            if (!mounted) return;
            Navigator.pop(context);

            Navigator.push(
              globalNavigatorKey.currentContext ?? context,
              MaterialPageRoute(
                builder: (context) => AppPage(
                  appId: app!.id,
                  flowType: cameFromSearch
                      ? AppAddFlowType.search
                      : AppAddFlowType.url,
                ),
              ),
            );
          });
        }
      } catch (e) {
        if (!mounted) return;
        showError(e, context);
      } finally {
        setState(() {
          gettingAppInfo = false;
        });
      }
    }

    Widget buildOptionSection({
      required int index,
      required int totalCount,
      required String id,
      required IconData icon,
      required String title,
      required bool initiallyExpanded,
      required Widget child,
    }) {
      final isExpanded = _expandedSections[id] ?? initiallyExpanded;
      return Column(
        children: [
          M3EExpandableSegmentedItem(
            index: index,
            totalCount: totalCount,
            isExpanded: isExpanded,
            onToggle: () {
              setState(() {
                _expandedSections[id] = !isExpanded;
              });
            },
            outerRadius: 24,
            innerRadius: 4,
            gap: 0,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            trailingPillSize: const Size(32, 32),
            expandMotion: M3EMotion.standardSpatialDefault,
            collapseMotion: M3EMotion.standardSpatialDefault,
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
                style: Theme.of(context).textTheme.titleMedium,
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
                    color: Theme.of(context).colorScheme.surfaceContainerLow,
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

    Widget getAdditionalOptsCol() {
      final sections = List<AppSettingSection>.from(
        pickedSource!.groupedAppSpecificSettingFormItems,
      );
      if (pickedSourceOverride != null &&
          pickedSource!.sourceConfigSettingFormItems.isNotEmpty) {
        final sourceConfigItems = pickedSource!.sourceConfigSettingFormItems
            .map((e) => [e.clone()])
            .toList();
        final sourceIdx = sections.indexWhere((s) => s.id == 'source');
        if (sourceIdx >= 0) {
          sections[sourceIdx] = AppSettingSection(
            id: sections[sourceIdx].id,
            title: sections[sourceIdx].title,
            icon: sections[sourceIdx].icon,
            items: [...sections[sourceIdx].items, ...sourceConfigItems],
            initiallyExpanded: sections[sourceIdx].initiallyExpanded,
          );
        } else {
          sections.insert(
            0,
            AppSettingSection(
              id: 'sourceConfig',
              title: t(
                'additionalOptsFor',
                args: [pickedSource?.name ?? 'source'.t()],
              ),
              icon: Icons.extension,
              items: sourceConfigItems,
              initiallyExpanded: true,
            ),
          );
        }
      }

      final totalCount = sections.length + 1;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          gap16,
          for (var i = 0; i < sections.length; i++)
            buildOptionSection(
              index: i,
              totalCount: totalCount,
              id: sections[i].id,
              icon: sections[i].icon,
              title: sections[i].title,
              initiallyExpanded: sections[i].initiallyExpanded,
              child: GeneratedForm(
                key: Key(
                  '${sections[i].id}-${pickedSource.runtimeType.toString()}-${pickedSource?.hostChanged.toString()}-${pickedSource?.hostIdenticalDespiteAnyChange.toString()}-$prefillVersion',
                ),
                items: sections[i].items.map((row) {
                  return row.map((e) {
                    var item = e.clone();
                    if (additionalSettings.containsKey(item.key)) {
                      item.defaultValue = additionalSettings[item.key];
                    }
                    return item;
                  }).toList();
                }).toList(),
                onValueChanges: (values, valid, isBuilding) {
                  additionalSettings.addAll(values);
                  _sectionValidity[sections[i].id] = valid;
                  final allValid = !_sectionValidity.values.contains(false);
                  if (additionalSettingsValid != allValid) {
                    additionalSettingsValid = allValid;
                    if (isBuilding) {
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted) setState(() {});
                      });
                    } else {
                      setState(() {});
                    }
                  }
                },
              ),
            ),
          buildOptionSection(
            index: sections.length,
            totalCount: totalCount,
            id: 'categories',
            icon: Icons.category,
            title: 'categories'.t(),
            initiallyExpanded: false,
            child: CategorySelector(
              alignment: WrapAlignment.start,
              showLabelWhenNotEmpty: false,
              addButtonEnabled: settingsProvider.categories.isEmpty,
              onSelected: (categories) {
                pickedCategories = categories;
              },
            ),
          ),
        ],
      );
    }

    return Dialog.fullscreen(
      child: Stack(
        children: [
          Scaffold(
            body: CustomScrollView(
              shrinkWrap: true,
              slivers: <Widget>[
                SliverAppBar.medium(
                  pinned: true,
                  title: Text('addApp'.t()),
                  actionsPadding: const EdgeInsetsDirectional.only(end: 16),
                  actions: [
                    if (gettingAppInfo || prefilling)
                      Padding(
                        padding: EdgeInsets.symmetric(horizontal: 16),
                        child: Center(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: M3ELoadingIndicator(
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                      )
                    else
                      M3EFilledButton(
                        onPressed:
                            pickedSource == null ||
                                (pickedSource!
                                        .combinedAppSpecificSettingFormItems
                                        .isNotEmpty &&
                                    !additionalSettingsValid)
                            ? null
                            : () {
                                context
                                    .read<SettingsProvider>()
                                    .selectionClick();
                                addApp();
                              },
                        child: Text('add'.t()),
                      ),
                  ],
                  leading: IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (pickedSource != null)
                          FutureBuilder(
                            builder: (ctx, val) {
                              return val.data != null && val.data!.isNotEmpty
                                  ? Text(
                                      val.data!,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    )
                                  : const SizedBox();
                            },
                            future: _sourceNoteFuture,
                          ),
                        if (pickedSource != null) getAdditionalOptsCol(),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          ConfettiWidget(
            confettiController: _confettiController,
            blastDirectionality: BlastDirectionality.explosive,
            colors: [
              Theme.of(context).colorScheme.primary,
              Colors.blue,
              Colors.green,
              Colors.red,
              Colors.purple,
            ],
          ),
        ],
      ),
    );
  }
}

class SelectionModal extends StatefulWidget {
  const SelectionModal({
    super.key,
    required this.entries,
    this.selectedByDefault = true,
    this.onlyOneSelectionAllowed = false,
    this.title,
    this.deselectThese = const [],
    this.showPickDifferentSources = false,
  });

  static const pickSourcesSentinel = '__pick_different_sources__';
  final bool showPickDifferentSources;
  final String? title;
  final Map<String, List<String>> entries;
  final bool selectedByDefault;
  final List<String> deselectThese;
  final bool onlyOneSelectionAllowed;

  @override
  State<SelectionModal> createState() => _SelectionModalState();
}

class _SelectionModalState extends State<SelectionModal> {
  Map<MapEntry<String, List<String>>, bool> entrySelections = {};
  String filterRegex = '';
  final TextEditingController _filterController = TextEditingController();

  @override
  void initState() {
    super.initState();
    for (var entry in widget.entries.entries) {
      entrySelections.putIfAbsent(
        entry,
        () =>
            widget.selectedByDefault &&
            !widget.onlyOneSelectionAllowed &&
            !widget.deselectThese.contains(entry.key),
      );
    }
    if (widget.selectedByDefault && widget.onlyOneSelectionAllowed) {
      selectOnlyOne(widget.entries.entries.first.key);
    }
  }

  @override
  void dispose() {
    _filterController.dispose();
    super.dispose();
  }

  void selectOnlyOne(String url) {
    for (var e in entrySelections.keys) {
      entrySelections[e] = e.key == url;
    }
  }

  void selectAll({bool deselect = false}) {
    for (var e in entrySelections.keys) {
      entrySelections[e] = !deselect;
    }
  }

  @override
  Widget build(BuildContext context) {
    Map<MapEntry<String, List<String>>, bool> filteredEntrySelections = {};
    entrySelections.forEach((key, value) {
      var searchableText = key.value.isEmpty ? key.key : key.value[0];
      try {
        if (filterRegex.isEmpty ||
            RegExp(
              filterRegex,
              caseSensitive: false,
            ).hasMatch(searchableText)) {
          filteredEntrySelections.putIfAbsent(key, () => value);
        }
      } catch (e) {
        if (filterRegex.isEmpty ||
            searchableText.toLowerCase().contains(filterRegex.toLowerCase())) {
          filteredEntrySelections.putIfAbsent(key, () => value);
        }
      }
    });

    Widget getSelectAllButton() {
      if (widget.onlyOneSelectionAllowed) {
        return const SizedBox.shrink();
      }
      var noneSelected = entrySelections.values.every((v) => v == false);
      final label = noneSelected
          ? 'selectAll'.t()
          : t('deselectX', args: ['all'.t()]);
      return Semantics(
        label: label,
        button: true,
        child: IconButton(
          tooltip: label,
          onPressed: () => setState(
            noneSelected ? selectAll : () => selectAll(deselect: true),
          ),
          icon: Icon(noneSelected ? Icons.select_all : Icons.deselect),
        ),
      );
    }

    return Dialog.fullscreen(
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.of(context).pop(),
            tooltip: 'cancel'.t(),
          ),
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(widget.title ?? 'pick'.t()),
              Text(
                'addApp'.t(),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          actionsPadding: const EdgeInsetsDirectional.only(end: 16),
          actions: [
            M3EFilledButton(
              onPressed: entrySelections.values.every((v) => v == false)
                  ? null
                  : () {
                      Navigator.of(context).pop(
                        entrySelections.entries
                            .where((entry) => entry.value)
                            .map((e) => e.key.key)
                            .toList(),
                      );
                    },
              child: Text(
                widget.onlyOneSelectionAllowed
                    ? 'pick'.t()
                    : t(
                        'selectX',
                        args: [
                          entrySelections.values
                              .where((b) => b)
                              .length
                              .toString(),
                        ],
                      ),
              ),
            ).withMaterialUiTheme(context),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            spacing: 8,
            children: [
              //const AppAddingProgressBar(currentStep: 1, totalSteps: 3),
              if (widget.showPickDifferentSources)
                Row(
                  children: [
                    Expanded(
                      child: M3EFilledButton.tonal(
                        child: Text('pickDifferentSources'.t()),
                        onPressed: () =>
                            Navigator.of(context)
                                .pop([SelectionModal.pickSourcesSentinel]),
                      ).withMaterialUiTheme(context),
                    ),
                  ],
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _filterController,
                      decoration: InputDecoration(
                        labelText: 'filter'.t(),
                        prefixIcon: const Icon(Icons.search),
                        suffixIcon: _filterController.text.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear),
                                onPressed: () {
                                  setState(() {
                                    _filterController.clear();
                                    filterRegex = '';
                                  });
                                },
                              )
                            : null,
                      ),
                      onChanged: (value) {
                        setState(() {
                          filterRegex = value;
                        });
                      },
                      validator: regExValidator,
                      autovalidateMode: AutovalidateMode.onUserInteraction,
                    ),
                  ),
                  if (!widget.onlyOneSelectionAllowed) ...[
                    const SizedBox(width: 8),
                    getSelectAllButton(),
                  ],
                ],
              ),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    children: [
                      if (widget.onlyOneSelectionAllowed)
                        RadioGroup<String>(
                          groupValue: entrySelections.entries
                              .where((e) => e.value)
                              .map((e) => e.key.key)
                              .firstOrNull,
                          onChanged: (value) {
                            if (value != null) {
                              setState(() => selectOnlyOne(value));
                            }
                          },
                          child: Column(
                            children: filteredEntrySelections.keys.map((entry) {
                              Widget urlLink = Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    entry.value.isEmpty
                                        ? entry.key
                                        : entry.value[0],
                                    style: TextStyle(
                                      fontWeight: FontWeight.bold,
                                    ),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              );

                              Widget? descriptionText = entry.value.length <= 1
                                  ? null
                                  : Text(
                                      entry.value[1].length > 128
                                          ? '${entry.value[1].substring(0, 128)}...'
                                          : entry.value[1],
                                      style: const TextStyle(fontSize: 12),
                                      maxLines: 3,
                                      overflow: TextOverflow.ellipsis,
                                    );

                              return RadioListTile<String>(
                                title: urlLink,
                                subtitle: descriptionText,
                                value: entry.key,
                              );
                            }).toList(),
                          ),
                        )
                      else
                        ...filteredEntrySelections.keys.map((entry) {
                          void selectThis(bool? value) {
                            setState(() {
                              value ??= false;
                              if (value! && widget.onlyOneSelectionAllowed) {
                                selectOnlyOne(entry.key);
                              } else {
                                entrySelections[entry] = value!;
                              }
                            });
                          }

                          Widget urlLink = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                entry.value.isEmpty
                                    ? entry.key
                                    : entry.value[0],
                                style: TextStyle(fontWeight: FontWeight.bold),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ],
                          );

                          Widget? descriptionText = entry.value.length <= 1
                              ? null
                              : Text(
                                  entry.value[1].length > 128
                                      ? '${entry.value[1].substring(0, 128)}...'
                                      : entry.value[1],
                                  style: const TextStyle(fontSize: 12),
                                  maxLines: 3,
                                  overflow: TextOverflow.ellipsis,
                                );

                          return CheckboxListTile(
                            title: urlLink,
                            subtitle: descriptionText,
                            value: entrySelections[entry],
                            onChanged: selectThis,
                            controlAffinity: ListTileControlAffinity.leading,
                          );
                        }),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    // Here is the end of the dialog
  }
}

class InstalledAppsDialog extends StatefulWidget {
  final List<PackageInfo> installedApps;
  final Set<String> addedAppIds;

  const InstalledAppsDialog({
    super.key,
    required this.installedApps,
    this.addedAppIds = const {},
  });

  @override
  State<InstalledAppsDialog> createState() => _InstalledAppsDialogState();
}

class _InstalledAppsDialogState extends State<InstalledAppsDialog> {
  bool showSystemApps = false;
  bool hideAddedApps = true;
  final Map<String, Uint8List> _iconCache = {};
  final Map<String, String> _labelCache = {};
  final Set<String> _loadedPackageNames = {};
  final Set<String> _loadingPackageNames = {};

  void _onNeedLoad(String packageName) async {
    if (_loadedPackageNames.contains(packageName) ||
        _loadingPackageNames.contains(packageName)) {
      return;
    }

    _loadingPackageNames.add(packageName);

    try {
      final app = widget.installedApps.firstWhere(
        (a) => a.packageName == packageName,
      );

      final labelFuture =
          app.applicationInfo?.getAppLabel() ?? Future<String?>.value(null);
      final iconFuture =
          app.applicationInfo?.getAppIcon() ?? Future<Uint8List?>.value(null);
      final label = await labelFuture;
      final icon = await iconFuture;

      if (mounted) {
        setState(() {
          if (label != null) {
            _labelCache[packageName] = label;
          }
          if (icon != null && icon.isNotEmpty) {
            _iconCache[packageName] = icon;
          }
          _loadedPackageNames.add(packageName);
          _loadingPackageNames.remove(packageName);
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loadedPackageNames.add(packageName);
          _loadingPackageNames.remove(packageName);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final filteredApps = widget.installedApps.where((app) {
      final flags = app.applicationInfo?.flags ?? 0;
      if (!showSystemApps && (flags & 0x00000001) != 0) return false;
      if (hideAddedApps && widget.addedAppIds.contains(app.packageName)) {
        return false;
      }
      return true;
    }).toList();

    return AlertDialog(
      title: Text('installedApps'.t()),
      content: SizedBox(
        width: double.maxFinite,
        height: MediaQuery.of(context).size.height * 0.6,
        child: Column(
          children: [
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('showSystemApps'.t()),
              value: showSystemApps,
              onChanged: (val) {
                setState(() {
                  showSystemApps = val ?? false;
                });
              },
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('hideAddedApps'.t()),
              value: hideAddedApps,
              onChanged: (val) {
                setState(() {
                  hideAddedApps = val ?? false;
                });
              },
            ),
            Expanded(
              child: ListView.builder(
                itemCount: filteredApps.length,
                itemBuilder: (context, index) {
                  final app = filteredApps[index];
                  final packageName = app.packageName ?? '';
                  return InstalledAppTile(
                    key: ValueKey(packageName),
                    app: app,
                    icon: _iconCache[packageName],
                    label: _labelCache[packageName],
                    isAdded: widget.addedAppIds.contains(packageName),
                    onNeedLoad: _onNeedLoad,
                  );
                },
              ),
            ),
          ],
        ),
      ),
      actions: [
        M3EFilledButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text('ok'.t()),
        ).withMaterialUiTheme(context),
      ],
    );
  }
}

class InstalledAppTile extends StatefulWidget {
  final PackageInfo app;
  final Uint8List? icon;
  final String? label;
  final bool isAdded;
  final ValueChanged<String> onNeedLoad;

  const InstalledAppTile({
    super.key,
    required this.app,
    this.icon,
    this.label,
    this.isAdded = false,
    required this.onNeedLoad,
  });

  @override
  State<InstalledAppTile> createState() => _InstalledAppTileState();
}

class _InstalledAppTileState extends State<InstalledAppTile> {
  late Uint8List? _icon;
  late String? _label;

  @override
  void initState() {
    super.initState();
    _icon = widget.icon;
    _label = widget.label;
    if (_icon == null || _label == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final packageName = widget.app.packageName;
        if (packageName != null && packageName.isNotEmpty) {
          widget.onNeedLoad(packageName);
        }
      });
    }
  }

  @override
  void didUpdateWidget(InstalledAppTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.icon != oldWidget.icon) {
      _icon = widget.icon;
    }
    if (widget.label != oldWidget.label) {
      _label = widget.label;
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      leading: _icon != null && _icon!.isNotEmpty
          ? Image.memory(
              _icon!,
              width: 40,
              height: 40,
              errorBuilder: (_, _, _) => const Icon(Icons.apps),
            )
          : const Icon(Icons.apps),
      title: Text(_label ?? (widget.app.packageName ?? 'Unknown')),
      subtitle: Text(widget.app.packageName ?? ''),
      trailing: widget.isAdded
          ? const Icon(Icons.check_circle, color: Colors.green)
          : null,
      onTap: () {
        Navigator.of(context).pop(widget.app.packageName);
      },
    );
  }
}
