import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/database/transaction_link_operations.dart' as db;
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/transaction_link.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:balance_sheet/utils/app_snack.dart';
import 'package:balance_sheet/widgets/transaction_link_picker.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

class TransactionLinksSection extends StatefulWidget {
  const TransactionLinksSection(
      {super.key, required this.transaction, required this.onOpen});
  final Transaction transaction;
  final Future<void> Function(Transaction) onOpen;
  @override
  State<TransactionLinksSection> createState() =>
      _TransactionLinksSectionState();
}

class _TransactionLinksSectionState extends State<TransactionLinksSection> {
  List<LinkedTransaction> _links = [];
  bool _loading = false;
  String? _error;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant TransactionLinksSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.transaction != oldWidget.transaction) _load();
  }

  Future<void> _load() async {
    final generation = ++_generation;
    if (widget.transaction.linkedAmountMinor == 0) {
      setState(() {
        _links = [];
        _error = null;
        _loading = false;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await db.getTransactionLinks(widget.transaction.id);
      if (!mounted || generation != _generation) return;
      setState(() => _links = rows);
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _error = 'Could not load linked transactions.');
      }
    } finally {
      if (mounted && generation == _generation) {
        setState(() => _loading = false);
      }
    }
  }

  Future<void> _link() async {
    AppHaptics.light();
    final result =
        await showTransactionLinkPicker(context, widget.transaction.id);
    if (result == null || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      AppSnack.show(
          'Linked',
          result == TransactionLinkSaveResult.refreshFailed
              ? 'Link saved. Reopen the list to refresh the totals.'
              : 'The matched amount is excluded from income and expenses.');
    });
  }

  Future<void> _unlink(LinkedTransaction link) async {
    AppHaptics.light();
    try {
      final result = await Get.find<TransactionController>()
          .unlinkTransactions(link.linkId, widget.transaction.id);
      if (!mounted || result == TransactionLinkSaveResult.busy) return;
      AppSnack.show(
          'Unlinked',
          result == TransactionLinkSaveResult.refreshFailed
              ? 'Link removed. Reopen the list to refresh the totals.'
              : 'The transactions are counted separately again.');
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'Could not unlink. Please try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final t = widget.transaction;
    final controller = Get.find<TransactionController>();
    return Obx(() {
      final busy = controller.savingTransactionLink.value;
      return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('LINKED TRANSACTIONS',
            style: Theme.of(context)
                .textTheme
                .labelSmall!
                .copyWith(color: p.textSecondary, letterSpacing: 1)),
        const SizedBox(height: 8),
        if (t.linkedAmountMinor > 0) ...[
          Text('Excluded from totals: ${formatAmount(t.matchedAmountMinor)}'),
          Text('Counted in totals: ${formatAmount(t.reportAmountMinor)}'),
          if (t.linkedAmountMinor > t.matchedAmountMinor)
            Text(
                'Some links are paused while a transaction is in Trash. Their amounts stay reserved until restored or unlinked.',
                style: TextStyle(color: p.textSecondary)),
        ] else
          Text(
              'Link an expense with its repayment to exclude the matched amount from income and expenses.',
              style: TextStyle(color: p.textSecondary)),
        if (_loading)
          const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: CircularProgressIndicator())),
        for (final link in _links)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(
                link.active ? Icons.link_rounded : Icons.link_off_rounded,
                color: p.mint),
            title: Text(link.transaction.description),
            subtitle: Text([
              [
                DateFormat('d MMM yyyy').format(link.transaction.date),
                if (link.contactName.isNotEmpty) link.contactName
              ].join(' · '),
              'Matched: ${formatAmount(link.amountMinor)}${link.active ? '' : ' · Paused (Trash)'}',
            ].join('\n')),
            onTap: link.transaction.deletedAt != null
                ? null
                : AppHaptics.wrap(() => widget.onOpen(link.transaction)),
            trailing: IconButton(
              tooltip: 'Unlink ${link.transaction.description}',
              icon: const Icon(Icons.link_off_rounded),
              onPressed: busy ? null : () => _unlink(link),
            ),
          ),
        if (_error != null)
          Row(children: [
            Expanded(child: Text(_error!, style: TextStyle(color: p.coral))),
            TextButton(onPressed: _load, child: const Text('Retry')),
          ]),
        if (t.deletedAt == null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: OutlinedButton.icon(
              onPressed: busy || t.availableToLinkMinor <= 0 ? null : _link,
              icon: busy
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.add_link_rounded),
              label: Text(busy
                  ? 'Saving link…'
                  : t.availableToLinkMinor <= 0
                      ? 'Fully linked'
                      : 'Link transaction'),
            ),
          ),
      ]);
    });
  }
}
