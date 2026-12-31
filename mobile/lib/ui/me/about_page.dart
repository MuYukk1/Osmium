import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:osmium_network/cloud_providers.dart';
import 'package:osmium_network/error_reference.dart';
import 'package:osmium_mobile/ui/me/error_reference_page.dart';

import 'package:osmium_mobile/core/i18n/osmium_l10n.dart';
import 'package:osmium_mobile/core/theme/osmium_theme.dart';
import 'package:osmium_mobile/ui/shared/app_background.dart';
import 'package:osmium_mobile/services/engine/platform_bridge.dart';
import 'package:osmium_mobile/ui/shared/home_widgets.dart';
import 'package:osmium_mobile/ui/shared/miuix_dialogs.dart';
import 'package:osmium_mobile/ui/shared/osmium_ui_kit.dart';
import 'package:osmium_mobile/ui/widgets/osmium_logo_animation.dart';

class AboutPage extends StatefulWidget {
  const AboutPage({super.key, required this.platformBridge});

  final PlatformBridge platformBridge;

  @override
  State<AboutPage> createState() => _AboutPageState();
}

class _AboutPageState extends State<AboutPage> {
  static const _repoPath = 'OsmiumRemote/Osmium';
  static const _repoUrl = 'https://github.com/$_repoPath';
  static const _contributorCount = 5;
  static final _github = Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 5),
      receiveTimeout: const Duration(seconds: 5),
      followRedirects: false,
      headers: const {
        'Accept': 'application/vnd.github+json',
        'User-Agent': 'Osmium Mobile',
      },
    ),
  );

  late final _buildInfo = widget.platformBridge.getAppBuildInfo();
  late final _contributors = _loadContributors();

  Future<List<String>> _loadContributors() async {
    try {
      final response = await _github.get<List<dynamic>>(
        'https://api.github.com/repos/$_repoPath/contributors',
        queryParameters: const {'per_page': _contributorCount},
      );
      return [
        for (final entry in (response.data ?? []).take(_contributorCount))
          if (entry case {'login': final String login}
              when login.isNotEmpty && login.length <= 64)
            login,
      ];
    } on DioException {
      return const [];
    }
  }

  Future<void> _openLink(String url) async {
    final opened = await widget.platformBridge.openExternalUrl(url);
    if (!opened && mounted) {
      showMiuixToast(context, context.l10n.aboutLinkFailed);
    }
  }

  Future<void> _copyHash(String hash) async {
    await Clipboard.setData(ClipboardData(text: hash));
    if (mounted) showMiuixToast(context, context.l10n.copied);
  }

  Future<void> _openErrorCodes() async {
    final strings = context.l10n;
    try {
      final reference = await ErrorReference.load(
        Localizations.localeOf(context).languageCode,
        rootBundle.loadString,
      );
      if (!mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => ErrorReferencePage(reference)),
      );
    } catch (_) {
      if (mounted) showMiuixToast(context, strings.errorCodeReferenceUnavailable);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return AppBackgroundScaffold(
      backgroundColor: OsmiumColors.pageBg(isDark),
      body: Column(
        children: [
          MobileTopBar(title: l10n.about),
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final padding = responsiveHorizontalPadding(
                  constraints.maxWidth,
                  maxWidth: 560,
                );
                return ListView(
                  padding: EdgeInsets.fromLTRB(
                    padding,
                    24,
                    padding,
                    bottomInset + 24,
                  ),
                  children: [
                    const Center(child: OsmiumLogoAnimation(size: 132)),
                    Text(
                      l10n.appTitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 36,
                        fontWeight: FontWeight.w700,
                        color: OsmiumColors.textPrimary(isDark),
                      ),
                    ),
                    const SizedBox(height: 28),
                    MobileCard(
                      child: Column(
                        children: [
                          MobileListTile(
                            title: l10n.errorCodeReference,
                            icon: Icons.manage_search_rounded,
                            onTap: _openErrorCodes,
                          ),
                          const MobileDivider(),
                          MobileListTile(
                            title: l10n.aboutGithubRepository,
                            subtitle: 'github.com/$_repoPath',
                            icon: Icons.source_outlined,
                            onTap: () => _openLink(_repoUrl),
                          ),
                          const MobileDivider(),
                          FutureBuilder<List<String>>(
                            future: _contributors,
                            builder: (context, snapshot) {
                              final names = snapshot.data ?? const [];
                              return MobileListTile(
                                title: l10n.aboutGithubContributors,
                                subtitle: names.isEmpty
                                    ? l10n.aboutViewContributors
                                    : names.join(', '),
                                icon: Icons.groups_outlined,
                                onTap: () =>
                                    _openLink('$_repoUrl/graphs/contributors'),
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    FutureBuilder(
                      future: _buildInfo,
                      builder: (context, snapshot) {
                        final buildInfo = snapshot.data;
                        final hash = buildInfo?.gitCommitHash ?? '';
                        final placeholder =
                            snapshot.connectionState == ConnectionState.done
                            ? l10n.aboutBuildInfoUnavailable
                            : l10n.loading;
                        return MobileCard(
                          child: Column(
                            children: [
                              MobileListTile(
                                title: l10n.aboutVersion,
                                trailingText: buildInfo?.version ?? placeholder,
                                icon: Icons.info_outline_rounded,
                                showChevron: false,
                              ),
                              const MobileDivider(),
                              MobileListTile(
                                title: l10n.aboutBuildHash,
                                subtitle: hash.isEmpty ? placeholder : hash,
                                icon: Icons.commit_rounded,
                                showChevron: false,
                                trailing: hash.isEmpty
                                    ? null
                                    : IconButton(
                                        tooltip: l10n.actionCopy,
                                        icon: const Icon(
                                          Icons.content_copy_rounded,
                                          size: 18,
                                        ),
                                        onPressed: () => _copyHash(hash),
                                      ),
                              ),
                              const MobileDivider(),
                              MobileListTile(
                                title: l10n.aboutOpenSourceLicenses,
                                icon: Icons.gavel_rounded,
                                onTap: () => showLicensePage(
                                  context: context,
                                  applicationName: l10n.appTitle,
                                  applicationVersion: buildInfo?.version,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                    const SizedBox(height: 22),
                    CloudProviders(
                      label: l10n.cloudProviderLabel,
                      lambda: l10n.cloudProviderLambda,
                      conjunction: l10n.cloudProviderAnd,
                      aliyun: l10n.cloudProviderAliyun,
                      style: TextStyle(
                        fontFamily: OsmiumTheme.fontFamily,
                        fontSize: 13,
                        color: OsmiumColors.textSecondary(isDark),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
