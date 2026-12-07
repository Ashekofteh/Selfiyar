/// Saved bank card vault dialogs and auxiliary gateway overlay views.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/finance/bank_card.dart';
import '../../../core/shared/persian.dart';

/// Copies [text] to the clipboard without throwing when the OS rejects
/// background clipboard writes during lifecycle transitions.
Future<void> copyGatewayValueQuietly(String text) async {
  try {
    await Clipboard.setData(ClipboardData(text: text));
  } catch (_) {
    // Fails on Android 10+ when the window loses focus during system transitions.
  }
}

/// Prompts whether to save [card] into the bank card vault, with CVV2 opt-in.
Future<SavedBankCard?> showSaveBankCardDialog(
  BuildContext context,
  SavedBankCard card,
) {
  return showDialog<SavedBankCard?>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _SaveBankCardDialog(card: card),
  );
}

class _SaveBankCardDialog extends StatefulWidget {
  const _SaveBankCardDialog({required this.card});

  final SavedBankCard card;

  @override
  State<_SaveBankCardDialog> createState() => _SaveBankCardDialogState();
}

class _SaveBankCardDialogState extends State<_SaveBankCardDialog> {
  late final TextEditingController _nameController;
  bool _saveCvv2 = false;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(
      text: widget.card.title ?? widget.card.bankName ?? 'کارت من',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final card = widget.card;
    final hasCvv2 = card.cvv2 != null && card.cvv2!.trim().isNotEmpty;

    return AlertDialog(
      title: const Row(
        children: [
          Icon(Icons.shield_outlined, color: Colors.teal),
          SizedBox(width: 8),
          Expanded(child: Text('ذخیره امن در گاوصندوق کارت‌ها')),
        ],
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'آیا مایلید شماره و تاریخ انقضای این کارت برای پرداخت‌های بعدی در گاوصندوق دستگاه ذخیره شود؟',
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.fingerprint, size: 16, color: Colors.teal),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    'در دستگاه‌های دارای قفل صفحه یا اثر انگشت، استفاده از کارت با احراز هویت دستگاه انجام می‌شود.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Colors.teal.shade800,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Theme.of(
                  context,
                ).colorScheme.primaryContainer.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: Theme.of(
                    context,
                  ).colorScheme.primary.withValues(alpha: 0.4),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        card.bankName ?? 'کارت شتاب',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      const Icon(Icons.payment, size: 20),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Directionality(
                    textDirection: TextDirection.ltr,
                    child: Text(
                      toPersianDigits(card.maskedPan),
                      style: const TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 16,
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  if (card.expMonth != null && card.expYear != null) ...[
                    const SizedBox(height: 6),
                    Text(
                      'انقضا: ${toPersianDigits(card.expYear!)}/${toPersianDigits(card.expMonth!)}${(_saveCvv2 && hasCvv2) ? ' | CVV2: ذخیره می‌شود' : ''}',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                  ],
                ],
              ),
            ),
            if (hasCvv2) ...[
              const SizedBox(height: 12),
              CheckboxListTile(
                value: _saveCvv2,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('ذخیره کد CVV2 همراه کارت (اختیاری)'),
                subtitle: const Text(
                  'برای درج خودکار در پرداخت‌های بعدی؛ قابل استفاده در همه دستگاه‌ها (حتی بدون اثر انگشت).',
                ),
                onChanged: (v) => setState(() => _saveCvv2 = v ?? false),
              ),
            ],
            const SizedBox(height: 16),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'نام دلخواه کارت',
                hintText: 'مثلاً: کارت سامان، کارت اصلی',
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(null),
          child: const Text('انصراف'),
        ),
        FilledButton.icon(
          onPressed: () {
            final title = _nameController.text.trim();
            Navigator.of(context).pop(
              card.copyWith(
                title: title.isNotEmpty
                    ? title
                    : (card.bankName ?? 'کارت من'),
                clearCvv2: !_saveCvv2,
              ),
            );
          },
          icon: const Icon(Icons.security),
          label: const Text('ذخیره امن کارت'),
        ),
      ],
    );
  }
}

/// Overlay displayed while Sekaad bridges the payment session to the bank.
class SekaadBridgingView extends StatelessWidget {
  const SekaadBridgingView({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 80,
              height: 80,
              padding: const EdgeInsets.all(18),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer.withValues(
                  alpha: 0.3,
                ),
                shape: BoxShape.circle,
              ),
              child: CircularProgressIndicator(
                strokeWidth: 3.5,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 24),
            Text(
              'در حال اتصال مستقیم به درگاه پرداخت بانکی...',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'لطفاً چند لحظه صبر کنید تا صفحه پرداخت بانک بارگذاری شود.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
          ],
        ),
      ),
    );
  }
}

/// Recovery view shown when the Android WebView renderer crashes.
class GatewayRendererRecoveryView extends StatelessWidget {
  const GatewayRendererRecoveryView({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.refresh_rounded,
              size: 56,
              color: theme.colorScheme.primary,
            ),
            const SizedBox(height: 20),
            Text(
              'صفحه درگاه بانکی متوقف شد',
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 10),
            Text(
              'برای ادامه پرداخت می‌توانید درگاه را مجدداً بارگذاری کنید یا به برنامه بازگردید.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh),
              label: const Text('تلاش مجدد'),
            ),
            const SizedBox(height: 10),
            OutlinedButton(
              onPressed: () {
                if (context.mounted) {
                  Navigator.of(context).pop();
                }
              },
              child: const Text('بازگشت به برنامه'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Overlay shown while returning from the bank and verifying the top-up.
class PortalReturnLoadingView extends StatelessWidget {
  const PortalReturnLoadingView({
    super.key,
    required this.portalReturnCompleted,
    required this.portalReturnFailed,
    required this.paymentSuccessDetected,
    required this.isFinishing,
    required this.onFinish,
  });

  final bool portalReturnCompleted;
  final bool portalReturnFailed;
  final bool paymentSuccessDetected;
  final bool isFinishing;
  final VoidCallback onFinish;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      width: double.infinity,
      color: theme.colorScheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Center(
        child: SingleChildScrollView(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 400),
                child: portalReturnCompleted
                    ? (portalReturnFailed
                          ? Container(
                              key: const ValueKey('failed'),
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                color: Colors.red.shade50,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.cancel_rounded,
                                size: 64,
                                color: Colors.red.shade700,
                              ),
                            )
                          : Container(
                              key: const ValueKey('done'),
                              width: 80,
                              height: 80,
                              decoration: BoxDecoration(
                                color: Colors.green.shade50,
                                shape: BoxShape.circle,
                              ),
                              child: Icon(
                                Icons.check_circle_rounded,
                                size: 64,
                                color: Colors.green.shade700,
                              ),
                            ))
                    : Container(
                        key: const ValueKey('loading'),
                        width: 80,
                        height: 80,
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primaryContainer.withValues(
                            alpha: 0.3,
                          ),
                          shape: BoxShape.circle,
                        ),
                        child: CircularProgressIndicator(
                          strokeWidth: 3.5,
                          color: theme.colorScheme.primary,
                        ),
                      ),
              ),
              const SizedBox(height: 24),
              Text(
                portalReturnCompleted
                    ? (portalReturnFailed
                          ? (paymentSuccessDetected
                                ? 'پرداخت بانکی موفق؛ در حال استعلام و شارژ حساب'
                                : 'تراکنش در سامانه دانشگاه ثبت نشد')
                          : 'پرداخت با موفقیت انجام شد')
                    : 'در حال ثبت نهایی در سامانه دانشگاه',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: (portalReturnFailed && !paymentSuccessDetected)
                      ? Colors.red.shade700
                      : null,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 10),
              Text(
                portalReturnCompleted
                    ? (portalReturnFailed
                          ? (paymentSuccessDetected
                                ? 'مبلغ از کارت بانکی کسر شد اما سامانه دانشگاه در ثبت خودکار با تأخیر مواجه گردید. برنامه در حال استعلام و تکمیل فرآیند است...'
                                : 'اطلاعات تراکنش در سامانه دانشگاه تأیید نشد. در صورت کسر وجه، مبلغ توسط بانک عودت خواهد شد.')
                          : 'در حال انتقال به برنامه و به‌روزرسانی موجودی...')
                    : 'ارتباط با سرور دانشگاه جهت تأیید تراکنش بانکی و افزایش اعتبار برقرار است. لطفاً شکیبا باشید...',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.6,
                ),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 32),
              FilledButton.tonal(
                onPressed: isFinishing ? null : onFinish,
                child: isFinishing
                    ? const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          SizedBox(width: 8),
                          Text('در حال به‌روزرسانی موجودی...'),
                        ],
                      )
                    : const Text('بازگشت به برنامه'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Desktop fallback view guiding external browser payment and quick card copy.
class DesktopGatewayView extends StatelessWidget {
  const DesktopGatewayView({
    super.key,
    required this.cards,
    required this.onFinish,
    required this.onReopenBrowser,
    this.onAuthenticateBiometric,
    this.onDeleteCard,
  });

  final List<SavedBankCard> cards;
  final VoidCallback onFinish;
  final VoidCallback onReopenBrowser;
  final Future<bool> Function()? onAuthenticateBiometric;
  final Future<void> Function(String id)? onDeleteCard;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.payment_outlined,
                    size: 64,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'انتقال به درگاه رسمی پرداخت شاپرک',
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'در نسخه ویندوز و مک، جهت حفظ بالاترین سطح امنیت بانکی، درگاه پرداخت شاپرک در مرورگر اصلی سیستم شما باز می‌شود.\n'
                    'پس از تکمیل تراکنش در مرورگر، روی دکمه «تکمیل و ثبت نهایی در برنامه» کلیک کنید تا موجودی حساب شما به‌روزرسانی شود.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                      height: 1.7,
                    ),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 24),
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    alignment: WrapAlignment.center,
                    children: [
                      FilledButton.icon(
                        onPressed: onFinish,
                        icon: const Icon(Icons.check_circle_outline),
                        label: const Text('تکمیل و ثبت نهایی در برنامه'),
                        style: FilledButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: onReopenBrowser,
                        icon: const Icon(Icons.open_in_browser),
                        label: const Text('باز کردن مجدد درگاه'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 12,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (cards.isNotEmpty) ...[
                    const SizedBox(height: 24),
                    const Divider(),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Icon(Icons.credit_card, size: 20),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'کپی سریع اطلاعات کارت‌های بانکی ذخیره‌شده:',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (final card in cards)
                      DesktopBankCardTile(
                        card: card,
                        onAuthenticateBiometric: onAuthenticateBiometric,
                        onDelete: onDeleteCard != null
                            ? () => onDeleteCard!(card.id)
                            : null,
                      ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact saved-card row for desktop quick clipboard copy.
class DesktopBankCardTile extends StatelessWidget {
  const DesktopBankCardTile({
    super.key,
    required this.card,
    this.onAuthenticateBiometric,
    this.onDelete,
  });

  final SavedBankCard card;
  final Future<bool> Function()? onAuthenticateBiometric;
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pan = card.cleanPan;
    final formattedPan = pan.length == 16
        ? '${pan.substring(0, 4)} - ${pan.substring(4, 8)} - ${pan.substring(8, 12)} - ${pan.substring(12, 16)}'
        : pan;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.payment, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  card.displayName,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  toPersianDigits(formattedPan),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontFamily: 'monospace',
                  ),
                  textDirection: TextDirection.ltr,
                ),
                if (card.expMonth != null && card.expYear != null)
                  Text(
                    'انقضا: ${toPersianDigits(card.expYear!)}/${toPersianDigits(card.expMonth!)}${card.cvv2 != null ? ' | CVV2: ذخیره امن' : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy, size: 18),
            tooltip: 'کپی شماره کارت',
            onPressed: () {
              unawaited(copyGatewayValueQuietly(pan));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    'شماره کارت ${card.displayName} در کلیپ‌بورد کپی شد.',
                  ),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
          ),
          if (card.expMonth != null && card.expYear != null)
            IconButton(
              icon: const Icon(Icons.calendar_today, size: 18),
              tooltip: 'کپی تاریخ انقضا',
              onPressed: () {
                final exp = '${card.expYear}/${card.expMonth}';
                unawaited(copyGatewayValueQuietly(exp));
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text('تاریخ انقضا ($exp) در کلیپ‌بورد کپی شد.'),
                    duration: const Duration(seconds: 2),
                  ),
                );
              },
            ),
          if (card.cvv2 != null && card.cvv2!.isNotEmpty)
            IconButton(
              icon: const Icon(Icons.password, size: 18),
              tooltip: 'کپی کد CVV2',
              onPressed: () async {
                if (onAuthenticateBiometric != null) {
                  final ok = await onAuthenticateBiometric!();
                  if (!ok) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text(
                            'احراز هویت انجام نشد. کد CVV2 کپی نشد.',
                          ),
                          backgroundColor: Colors.red,
                        ),
                      );
                    }
                    return;
                  }
                }
                await copyGatewayValueQuietly(card.cvv2!);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('کد CVV2 در کلیپ‌بورد کپی شد.'),
                      duration: Duration(seconds: 2),
                    ),
                  );
                }
              },
            ),
          if (onDelete != null)
            IconButton(
              icon: const Icon(Icons.delete_outline, size: 18),
              tooltip: 'حذف کارت',
              onPressed: onDelete,
            ),
        ],
      ),
    );
  }
}
