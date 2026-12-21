import 'package:material_ui/material_ui.dart';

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
    return Card(
      key: ValueKey('session-tip-${widget.id}'),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsetsDirectional.fromSTEB(16, 10, 6, 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(widget.icon, size: 20, color: theme.colorScheme.primary),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  widget.text,
                  style: TextStyle(
                    color: theme.colorScheme.onSurfaceVariant,
                    height: 1.5,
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
