/// Dialog displaying mandatory university announcements read from
/// `/MyCullinan/MyMessage.aspx` after automatically unlocking an account.
library;

import 'package:flutter/material.dart';

import '../../../core/meal/models.dart';
import '../../../core/portal/portal.dart';
import '../../../core/shared/persian.dart';

/// A deduplicated announcement prepared for presentation in [PortalMessageDialog].
class PortalMessageEntry {
  const PortalMessageEntry({
    required this.title,
    required this.body,
    required this.sentDate,
    required this.sentTime,
    required this.accountLabels,
  });

  final String title;
  final String body;
  final String sentDate;
  final String sentTime;
  final List<String> accountLabels;
}

/// Shows one or more mandatory portal announcements in a readable RTL dialog.
class PortalMessageDialog extends StatelessWidget {
  const PortalMessageDialog({super.key, required this.entries});

  final List<PortalMessageEntry> entries;

  /// Deduplicates identical announcements unlocked across multiple accounts
  /// while merging affected account names in arrival order.
  static List<PortalMessageEntry> groupMessages(
    List<PortalMessage> messages,
    String Function(AccountId accountId) labelFor,
  ) {
    final grouped = <String, _MutableEntry>{};
    for (final msg in messages) {
      final rawLabel = labelFor(msg.accountId).trim();
      final label = rawLabel.isEmpty ? msg.accountId : rawLabel;
      final existing = grouped[msg.dedupeKey];
      if (existing == null) {
        grouped[msg.dedupeKey] = _MutableEntry(
          title: msg.title.trim(),
          body: msg.body.trim(),
          sentDate: msg.sentDate.trim(),
          sentTime: msg.sentTime.trim(),
          accountLabels: [label],
        );
      } else {
        if (!existing.accountLabels.contains(label)) {
          existing.accountLabels.add(label);
        }
        final incomingBody = msg.body.trim();
        if (incomingBody.length > existing.body.length) {
          existing.body = incomingBody;
        }
        if (existing.title.isEmpty && msg.title.trim().isNotEmpty) {
          existing.title = msg.title.trim();
        }
      }
    }

    return grouped.values
        .map(
          (e) => PortalMessageEntry(
            title: e.title,
            body: e.body,
            sentDate: e.sentDate,
            sentTime: e.sentTime,
            accountLabels: List.unmodifiable(e.accountLabels),
          ),
        )
        .toList();
  }

  /// Presents [PortalMessageDialog] above [context].
  static Future<void> show(
    BuildContext context, {
    required List<PortalMessageEntry> entries,
  }) {
    return showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (_) => PortalMessageDialog(entries: entries),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final count = entries.length;
    final dialogTitle = count <= 1
        ? 'اطلاعیه جدید سامانه تغذیه'
        : 'اطلاعیه‌های جدید سامانه تغذیه (${toPersianDigits(count)})';
    final infoText = count <= 1
        ? 'این اطلاعیه خوانده‌نشده دسترسی حساب در سامانه را مسدود کرده بود؛ با باز کردن خودکار آن، دسترسی حساب بازیابی شد.'
        : 'این اطلاعیه‌های خوانده‌نشده دسترسی حساب در سامانه را مسدود کرده بودند؛ با باز کردن خودکار آن‌ها، دسترسی حساب بازیابی شد.';

    return Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
        contentPadding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
        actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        title: Row(
          children: [
            Icon(Icons.campaign_outlined, color: colors.primary, size: 24),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                dialogTitle,
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 420),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: colors.secondaryContainer.withValues(alpha: 0.45),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      infoText,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: colors.onSecondaryContainer,
                        height: 1.5,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (var i = 0; i < entries.length; i++) ...[
                    if (i > 0) const SizedBox(height: 10),
                    _MessageCard(entry: entries[i]),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('متوجه شدم'),
          ),
        ],
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({required this.entry});

  final PortalMessageEntry entry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final title = entry.title.isNotEmpty ? entry.title : 'اطلاعیه سامانه';
    final body = entry.body.isNotEmpty ? entry.body : title;
    final sentParts = <String>[
      if (entry.sentDate.isNotEmpty) entry.sentDate,
      if (entry.sentTime.isNotEmpty) entry.sentTime,
    ];
    final sentStamp = sentParts.isEmpty
        ? null
        : 'ارسال: ${toPersianDigits(sentParts.join(' • '))}';

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        border: Border.all(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            title,
            style: theme.textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.bold,
              color: colors.onSurface,
            ),
          ),
          if (sentStamp != null || entry.accountLabels.isNotEmpty) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (sentStamp != null)
                  Text(
                    sentStamp,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                if (entry.accountLabels.isNotEmpty)
                  Text(
                    'حساب: ${entry.accountLabels.join('، ')}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: colors.primary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ],
          const Divider(height: 16),
          SelectableText(
            body,
            textDirection: TextDirection.rtl,
            style: theme.textTheme.bodyMedium?.copyWith(height: 1.6),
          ),
        ],
      ),
    );
  }
}

class _MutableEntry {
  _MutableEntry({
    required this.title,
    required this.body,
    required this.sentDate,
    required this.sentTime,
    required this.accountLabels,
  });

  String title;
  String body;
  final String sentDate;
  final String sentTime;
  final List<String> accountLabels;
}
