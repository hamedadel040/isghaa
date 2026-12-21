// Language switcher widgets for Isghaa (Arabic RTL / English and
// Indonesian LTR).
//
// Labels always use each language's native name (العربية / English /
// Bahasa Indonesia) so the
// control stays findable whatever the current UI language is. Changing the
// language goes through LanguageController, which persists the choice
// locally and notifies the app to rebuild with the new strings/direction.

import 'package:material_ui/material_ui.dart';

import 'i18n.dart';
import 'design_system.dart';

/// Segmented العربية | English | Bahasa Indonesia switcher. Drop it in settings, the drawer,
/// or the worship screen. Pass [controller] (defaults to the app-wide
/// instance) or use [value]/[onChanged] for a controlled widget.
class LanguageSwitcher extends StatelessWidget {
  const LanguageSwitcher({
    super.key,
    this.controller,
    this.value,
    this.onChanged,
    this.showLabel = true,
  }) : assert(
         controller == null || (value == null && onChanged == null),
         'Pass either controller or value/onChanged, not both',
       );

  final LanguageController? controller;
  final AppLanguage? value;
  final ValueChanged<AppLanguage>? onChanged;

  /// Show the localized language caption above the segments.
  final bool showLabel;

  @override
  Widget build(BuildContext context) {
    final effectiveController =
        controller ?? (value == null ? LanguageController.instance : null);
    if (effectiveController == null) {
      return _build(context, value!, onChanged ?? (_) {});
    }
    return ListenableBuilder(
      listenable: effectiveController,
      builder: (context, _) => _build(
        context,
        effectiveController.language,
        effectiveController.setLanguage,
      ),
    );
  }

  Widget _build(
    BuildContext context,
    AppLanguage current,
    ValueChanged<AppLanguage> onSelect,
  ) {
    final strings = current.strings;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (showLabel) ...[
          Text(
            strings.language,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: DsSpacing.sm),
        ],
        Semantics(
          label: strings.language,
          child: SegmentedButton<AppLanguage>(
            segments: [
              for (final language in AppLanguage.values)
                ButtonSegment<AppLanguage>(
                  value: language,
                  icon: const Icon(Icons.language_outlined),
                  // Native name on purpose: recognizable in any UI.
                  // FittedBox keeps "Bahasa Indonesia" inside its
                  // segment on narrow screens / large text instead
                  // of overflowing the row.
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(language.nativeName, maxLines: 1),
                  ),
                ),
            ],
            selected: {current},
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) onSelect(selection.first);
            },
            showSelectedIcon: false,
          ),
        ),
      ],
    );
  }
}

/// Compact list-tile variant for the drawer/settings: shows the current
/// language and opens a menu with all options.
class LanguageSwitcherTile extends StatelessWidget {
  const LanguageSwitcherTile({super.key, this.controller});

  final LanguageController? controller;

  @override
  Widget build(BuildContext context) {
    final effectiveController = controller ?? LanguageController.instance;
    return ListenableBuilder(
      listenable: effectiveController,
      builder: (context, _) {
        final current = effectiveController.language;
        final strings = current.strings;
        return ListTile(
          leading: const Icon(Icons.language_outlined),
          title: Text(strings.language),
          subtitle: Text(current.nativeName),
          trailing: PopupMenuButton<AppLanguage>(
            tooltip: strings.language,
            initialValue: current,
            onSelected: effectiveController.setLanguage,
            itemBuilder: (context) => [
              for (final language in AppLanguage.values)
                PopupMenuItem<AppLanguage>(
                  value: language,
                  child: Row(
                    children: [
                      Icon(
                        language == current
                            ? Icons.check_circle_outline
                            : Icons.circle_outlined,
                        size: 20,
                      ),
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(
                          language.nativeName,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
