import 'dart:convert';

import 'package:http/http.dart';
import 'package:updatium/app_sources/github.dart';
import 'package:updatium/components/generated_form.dart';
import 'package:updatium/custom_errors.dart';
import 'package:updatium/providers/source_provider.dart';

/// GitHub Actions workflow artifacts as a standalone source.
/// URL form: https://github.com/[owner]/[repo]/actions
/// Artifacts are ZIPs, exposed as "[artifact name].zip" so `apkFilterRegEx`
/// and the zip-container flow apply. Downloads require a GitHub token.
class GithubActions extends GitHub {
  GithubActions({super.hostChanged}) {
    name = 'GitHub Actions';
    canSearch = false;
    searchQuerySettingFormItems = [];
    allowIncludeZips = true;
    allowIncludeTarballs = false;
    additionalSourceAppSpecificSettingFormItems = [
      [
        GeneratedFormTextField(
          'actionsWorkflow',
          label: 'Workflow file (e.g. build.yml)',
          required: false,
        ),
      ],
      [
        GeneratedFormTextField(
          'actionsBranch',
          label: 'Branch (optional)',
          required: false,
        ),
      ],
    ];
  }

  String _repoUrl(String standardUrl) =>
      standardUrl.replaceFirst(RegExp(r'/actions/?$'), '');

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    return SourceProvider().standardizeUrlWithRegex(
      url,
      '^https?://(www\\.)?${getSourceRegex(hosts)}/[^/]+/[^/]+/actions',
      sourceName: name,
    );
  }

  @override
  Future<String> convertStandardUrlToAPIUrl(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) => super.convertStandardUrlToAPIUrl(
    _repoUrl(standardUrl),
    additionalSettings,
  );

  @override
  AppNames getAppNames(String standardUrl) =>
      super.getAppNames(_repoUrl(standardUrl));

  @override
  String? changeLogPageFromStandardUrl(String standardUrl) => standardUrl;

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    final token = await getTokenIfAny(additionalSettings);
    if (token == null || token.isEmpty) {
      throw Exception('GitHub token required for Actions artifacts');
    }
    final api = await convertStandardUrlToAPIUrl(
      standardUrl,
      additionalSettings,
    );
    final wf = (additionalSettings['actionsWorkflow'] as String? ?? '').trim();
    final branch = (additionalSettings['actionsBranch'] as String? ?? '')
        .trim();

    final runsUrl =
        Uri.parse(
              '$api/actions/${wf.isEmpty ? 'runs' : 'workflows/${Uri.encodeComponent(wf)}/runs'}',
            )
            .replace(
              queryParameters: {
                'status': 'success',
                'per_page': '10',
                'exclude_pull_requests': 'true',
                if (branch.isNotEmpty) 'branch': branch,
              },
            )
            .toString();

    final runsRes = await sourceRequest(runsUrl, additionalSettings);
    if (runsRes.statusCode != 200) {
      rateLimitErrorCheck(runsRes);
      throw getUpdatiumHttpError(runsRes);
    }
    final runs = jsonDecode(runsRes.body)['workflow_runs'] as List<dynamic>;

    for (final run in runs) {
      final Response artRes = await sourceRequest(
        '$api/actions/runs/${run['id']}/artifacts',
        additionalSettings,
      );
      if (artRes.statusCode != 200) {
        rateLimitErrorCheck(artRes);
        throw getUpdatiumHttpError(artRes);
      }
      final all = (jsonDecode(artRes.body)['artifacts'] as List<dynamic>)
          .where((a) => a['expired'] != true)
          .map(
            (a) => MapEntry<String, String>(
              '${a['name']}.zip',
              a['archive_download_url'] as String,
            ),
          )
          .toList();
      final filtered = filterApks(
        all,
        additionalSettings['apkFilterRegEx'],
        additionalSettings['invertAPKFilter'],
      );
      if (filtered.isEmpty && additionalSettings['trackOnly'] != true) continue;

      final sha = run['head_sha'] as String? ?? '';
      final msg = run['head_commit']?['message'] as String?;
      return APKDetails(
        '${run['run_number']}-${sha.length >= 7 ? sha.substring(0, 7) : sha}',
        filtered,
        getAppNames(standardUrl),
        releaseDate: run['updated_at'] != null
            ? DateTime.parse(run['updated_at'])
            : null,
        changeLog: (msg == null || msg.isEmpty) ? null : msg,
        allAssetUrls: all,
      );
    }
    throw NoReleasesError();
  }
}
