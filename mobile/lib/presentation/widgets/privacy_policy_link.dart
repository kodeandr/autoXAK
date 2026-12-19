import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../widgets/theme.dart';

/// Public URL of the personal-data processing policy (152-ФЗ).
///
/// Served by the autoXAK backend on the production domain. Kept in one place
/// so the legal page can move without touching every screen that links to it.
const String kPrivacyPolicyUrl = 'https://autoxak.ru/privacy';

/// Opens [kPrivacyPolicyUrl] in the platform browser.
///
/// Deliberately uses the external browser rather than an in-app webview: the
/// policy is a static legal document and the app must not observe or log the
/// user's navigation there.
Future<bool> openPrivacyPolicy() async {
  final uri = Uri.parse(kPrivacyPolicyUrl);
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (error) {
    if (kDebugMode) {
      debugPrint('Could not open privacy policy: ${error.runtimeType}');
    }
    return false;
  }
}

/// Clickable «Политика обработки ПДн» link with an optional legal footnote.
///
/// Shown on the welcome screen and in the garage so the policy is reachable
/// both before registration and from inside the app (152-ФЗ, ст. 14 и 18.1).
class PrivacyPolicyLink extends StatelessWidget {
  const PrivacyPolicyLink({super.key, this.showFootnote = false});

  /// Adds the consent line shown under the login/registration buttons.
  final bool showFootnote;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TextButton(
          onPressed: () async {
            final opened = await openPrivacyPolicy();
            if (!opened && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Не удалось открыть страницу политики'),
                ),
              );
            }
          },
          style: TextButton.styleFrom(
            foregroundColor: AppTheme.colorTextSecondary,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            minimumSize: Size.zero,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: const Text(
            'Политика обработки ПДн',
            style: TextStyle(
              fontSize: 13,
              decoration: TextDecoration.underline,
              decorationColor: AppTheme.colorTextSecondary,
            ),
          ),
        ),
        if (showFootnote) ...[
          const SizedBox(height: 6),
          const Text(
            'Продолжая, вы соглашаетесь с обработкой\n'
            'персональных данных (152-ФЗ)',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 11,
              height: 1.35,
              color: AppTheme.colorTextSecondary,
            ),
          ),
        ],
      ],
    );
  }
}
