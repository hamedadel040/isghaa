import 'package:material_ui/material_ui.dart';

import 'design_system.dart';
import 'i18n.dart';

/// كارت الضروري في بداية الجلسة: سطر واحد يظهر مرة في جلسة
/// التطبيق ويختفي نهائيًا عند إغلاقه، بدل جدار شرح ثابت يزاحم
/// الفعل الرئيسي في كل زيارة (نمط كارت الجلسة في التطبيقات
/// الناجحة). الإخفاء داخل الجلسة فقط بلا مفتاح تخزين جديد.
class SessionTipCard extends StatefulWidget {
  const SessionTipCard({
    super.key,
    required this.id,
    required this.text,
    this.icon = Icons.info_outline,
  });

  final String id;
  final String text;
  final IconData icon;

  static final Set<String> _dismissed = {};

  /// للاختبارات: إعادة إظهار كل الكروت.
  static void resetForTesting() => _dismissed.clear();

  @override
  State<SessionTipCard> createState() => _SessionTipCardState();
}

class _SessionTipCardState extends State<SessionTipCard> {
  @override
  Widget build(BuildContext context) {
    if (SessionTipCard._dismissed.contains(widget.id)) {
      return const SizedBox.shrink();
    }
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: DsSpacing.lg),
      child: DsCard(
        key: ValueKey('session-tip-${widget.id}'),
        padding: const EdgeInsetsDirectional.fromSTEB(
          DsSpacing.lg,
          DsSpacing.md,
          DsSpacing.xs,
          DsSpacing.md,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(widget.icon, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: DsSpacing.md),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: DsSpacing.xs),
                child: Text(
                  widget.text,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
            IconButton(
              key: ValueKey('session-tip-close-${widget.id}'),
              tooltip: context.strings.commonClose,
              icon: const Icon(Icons.close, size: 20),
              onPressed: () =>
                  setState(() => SessionTipCard._dismissed.add(widget.id)),
            ),
          ],
        ),
      ),
    );
  }
}
