import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../widgets/app_buttons.dart';
import '../../l10n/app_locale.dart';
import '../../widgets/adaptive_ui.dart';
import '../../widgets/app_feedback.dart';
import '../../widgets/app_popup.dart';

enum AppLegalDocument {
  terms('使用须知'),
  disclaimer('免责声明'),
  privacy('隐私政策');

  const AppLegalDocument(this.title);

  final String title;

  void open(BuildContext context, Locale locale) {
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final body = DefaultAssetBundle.of(context).loadString(
      'assets/onboarding/$name.${locale.languageCode}.md',
    );
    Navigator.of(context).push<void>(MaterialPageRoute(
      builder: (_) => _LegalDocumentPage(title: tr(title), body: body),
    ));
  }
}

class SetupLegalConsent extends StatelessWidget {
  const SetupLegalConsent({
    super.key,
    required this.accepted,
    required this.onChanged,
  });

  static const _acceptance = '我已阅读并同意《使用须知》、《免责声明》及《隐私政策》。';

  final bool accepted;
  final ValueChanged<bool> onChanged;

  static Future<bool?> confirm(BuildContext context) => AppPopup.dialog<bool>(
        context: context,
        builder: (context) => AppDialog(
          title: Text(tr('使用前请阅读')),
          content: _LegalLinks(
            sentence: tr('请阅读并同意《使用须知》、《免责声明》及《隐私政策》后继续。'),
          ),
          actions: [
            AppActionButton(
              variant: AppButtonVariant.text,
              onPressed: () => AppPopup.close(context, false),
              child: Text(tr('不同意')),
            ),
            AppActionButton(
              onPressed: () => AppPopup.close(context, true),
              child: Text(tr('同意并继续')),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Checkbox(
            key: const ValueKey('setup_legal_consent'),
            semanticLabel: tr(_acceptance),
            value: accepted,
            onChanged: (value) => onChanged(value ?? false),
          ),
          Expanded(
            child: _LegalLinks(
              sentence: tr(_acceptance),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      );
}

class _LegalLinks extends StatelessWidget {
  const _LegalLinks({required this.sentence, this.style});

  final String sentence;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final locale = AppLocaleScope.watch(context).locale;
    final labels = {
      for (final document in AppLegalDocument.values)
        (locale.languageCode == 'zh'
            ? '《${document.title}》'
            : tr(document.title)): document,
    };
    final pattern = RegExp(labels.keys.map(RegExp.escape).join('|'));
    final primary = Theme.of(context).colorScheme.primary;
    final buttonStyle = TextButton.styleFrom(
      foregroundColor: primary,
      textStyle: style ?? DefaultTextStyle.of(context).style,
      padding: EdgeInsets.zero,
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.standard,
      animationDuration: Duration.zero,
    ).copyWith(
      overlayColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.focused)
            ? primary.withValues(alpha: .12)
            : Colors.transparent,
      ),
    );

    final spans = <InlineSpan>[];
    var offset = 0;
    for (final match in pattern.allMatches(sentence)) {
      final label = match.group(0)!;
      final document = labels[label]!;
      spans.add(TextSpan(text: sentence.substring(offset, match.start)));
      spans.add(WidgetSpan(
        alignment: PlaceholderAlignment.baseline,
        baseline: TextBaseline.alphabetic,
        child: AppActionButton(
          variant: AppButtonVariant.text,
          showPressFeedback: false,
          key: ValueKey('setup_legal_${document.name}'),
          style: buttonStyle,
          onPressed: () => document.open(context, locale),
          child: Text(label),
        ),
      ));
      offset = match.end;
    }
    spans.add(TextSpan(text: sentence.substring(offset)));
    return Text.rich(TextSpan(children: spans), style: style);
  }
}

class _LegalDocumentPage extends StatelessWidget {
  const _LegalDocumentPage({required this.title, required this.body});

  final String title;
  final Future<String> body;

  Future<void> _openReference(BuildContext context, String? url) async {
    final uri = Uri.tryParse(url ?? '');
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) return;
    try {
      if (await launchUrl(uri, mode: LaunchMode.externalApplication)) return;
    } catch (_) {
      // Report a launcher failure in the document page.
    }
    if (!context.mounted) return;
    AppFeedback.showSnackBar(
      context,
      tr('无法打开链接，请检查浏览器设置'),
      tone: AppFeedbackTone.error,
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(title)),
        body: SafeArea(
          child: AdaptiveContent(
            child: FutureBuilder<String>(
              future: body,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return Center(child: Text(tr('无法读取此文档')));
                }
                final text = snapshot.data;
                if (text == null) {
                  return const Center(child: CircularProgressIndicator());
                }
                return Markdown(
                  data: text,
                  padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
                  onTapLink: (_, url, __) => _openReference(context, url),
                );
              },
            ),
          ),
        ),
      );
}
