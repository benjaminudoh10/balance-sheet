import 'dart:math' as math;

import 'package:balance_sheet/controllers/currency_controller.dart';
import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/controllers/transaction_link_picker_controller.dart';
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction_link.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:balance_sheet/widgets/inputs.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';

Future<TransactionLinkSaveResult?> showTransactionLinkPicker(
    BuildContext context, int sourceId) {
  final p = AppPalette.of(context);
  return showModalBottomSheet<TransactionLinkSaveResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: p.overlay,
    builder: (_) => TransactionLinkPicker(sourceId: sourceId),
  );
}

class TransactionLinkPicker extends StatefulWidget {
  const TransactionLinkPicker({super.key, required this.sourceId});
  final int sourceId;
  @override
  State<TransactionLinkPicker> createState() => _TransactionLinkPickerState();
}

class _TransactionLinkPickerState extends State<TransactionLinkPicker> {
  late final TransactionLinkPickerController _picker;
  final _search = TextEditingController();
  final _amount = TextEditingController();
  TransactionLinkCandidate? _selected;
  bool _saving = false;
  String? _saveError;

  @override
  void initState() {
    super.initState();
    _picker = TransactionLinkPickerController(widget.sourceId)..load();
  }

  @override
  void dispose() {
    _picker.onClose();
    _search.dispose();
    _amount.dispose();
    super.dispose();
  }

  void _select(TransactionLinkCandidate candidate) {
    final source = _picker.source.value;
    if (source == null) return;
    AppHaptics.selection();
    FocusScope.of(context).unfocus();
    setState(() {
      _selected = candidate;
      _saveError = null;
      _amount.text = (math.min(source.availableToLinkMinor,
                  candidate.transaction.availableToLinkMinor) /
              100)
          .toStringAsFixed(2);
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    final source = _picker.source.value;
    final selected = _selected;
    final amount = parseMoneyStringToMinor(_amount.text);
    if (source == null || selected == null) return;
    if (amount == null ||
        amount <= 0 ||
        amount > source.availableToLinkMinor ||
        amount > selected.transaction.availableToLinkMinor) {
      setState(() => _saveError =
          'Enter a positive amount within both transactions’ available amounts.');
      return;
    }
    setState(() {
      _saving = true;
      _saveError = null;
    });
    FocusScope.of(context).unfocus();
    try {
      final result = await Get.find<TransactionController>()
          .linkTransactions(source.id, selected.transaction.id, amount);
      if (!mounted) return;
      if (result == TransactionLinkSaveResult.busy) {
        setState(() {
          _saving = false;
          _saveError = 'Another link is saving. Please try again.';
        });
        return;
      }
      // A lock route may have appeared while saving; dismiss only this sheet.
      final route = ModalRoute.of(context);
      if (route != null && route.isActive) {
        if (route.isCurrent) {
          Navigator.of(context).pop(result);
        } else {
          Navigator.of(context).removeRoute(route, result);
        }
      }
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = error is TransactionLinkException
            ? error.message
            : 'Could not save the link. Please try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = AppPalette.of(context);
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    final height = math.min(
        760.0,
        (MediaQuery.sizeOf(context).height -
                inset -
                MediaQuery.paddingOf(context).top) *
            0.9);
    return Padding(
      padding: EdgeInsets.only(bottom: inset),
      child: Container(
        height: height,
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
            color: p.surfaceElevated,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: p.border)),
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            if (_selected != null)
              IconButton(
                tooltip: 'Choose another transaction',
                onPressed: _saving
                    ? null
                    : AppHaptics.wrap(() {
                        setState(() {
                          _selected = null;
                          _saveError = null;
                        });
                        _picker.load();
                      }),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
            Expanded(
                child: Text('Link transaction',
                    style: Theme.of(context).textTheme.titleLarge)),
            IconButton(
                tooltip: 'Close',
                onPressed: _saving
                    ? null
                    : AppHaptics.wrap(() => Navigator.of(context).pop()),
                icon: const Icon(Icons.close_rounded)),
          ]),
          const SizedBox(height: 12),
          Expanded(
              child: _selected == null ? _buildSearch(p) : _buildPreview(p)),
        ]),
      ),
    );
  }

  Widget _buildSearch(AppPalette p) => Column(children: [
        TextField(
          controller: _search,
          onChanged: _picker.search,
          decoration: const InputDecoration(
              labelText: 'Search description or contact',
              prefixIcon: Icon(Icons.search_rounded)),
        ),
        const SizedBox(height: 8),
        Expanded(child: Obx(() {
          if (_picker.loading.value) {
            return const Center(child: CircularProgressIndicator());
          }
          final error = _picker.error.value;
          final rows = _picker.candidates;
          if (rows.isEmpty) {
            return Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(
                  error ??
                      (_picker.source.value?.availableToLinkMinor == 0
                          ? 'This transaction is fully linked.'
                          : 'No matching transactions available to link.'),
                  textAlign: TextAlign.center),
              if (error != null)
                TextButton(onPressed: _picker.load, child: const Text('Retry')),
            ]));
          }
          return ListView.separated(
            itemCount: rows.length + 1,
            separatorBuilder: (_, __) => Divider(color: p.border),
            itemBuilder: (context, index) {
              if (index == rows.length) {
                return Column(children: [
                  if (error != null)
                    Text(error, style: TextStyle(color: p.coral)),
                  if (_picker.loadingMore.value)
                    const Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator())
                  else if (_picker.hasMore.value)
                    TextButton(
                        onPressed: _picker.loadMore,
                        child: Text(error == null ? 'Load more' : 'Retry')),
                ]);
              }
              final candidate = rows[index];
              final t = candidate.transaction;
              return ListTile(
                key: ValueKey('link_candidate_${t.id}'),
                contentPadding: EdgeInsets.zero,
                onTap: () => _select(candidate),
                title: Text(t.description),
                subtitle: Text([
                  [
                    DateFormat('d MMM yyyy').format(t.date),
                    if (candidate.contactName.isNotEmpty) candidate.contactName
                  ].join(' · '),
                  'Amount: ${formatTransactionDisplayAmount(t)}',
                  'Available: ${formatAmount(t.availableToLinkMinor)}',
                  if (t.linkedAmountMinor > 0)
                    'Already linked: ${formatAmount(t.linkedAmountMinor)}',
                ].join('\n')),
                trailing: const Icon(Icons.chevron_right_rounded),
              );
            },
          );
        })),
      ]);

  Widget _buildPreview(AppPalette p) {
    final source = _picker.source.value!;
    final target = _selected!.transaction;
    final amount = parseMoneyStringToMinor(_amount.text) ?? 0;
    final expense =
        source.type == TransactionType.expenditure ? source : target;
    final income = source.type == TransactionType.income ? source : target;
    final code = Get.find<CurrencyController>().lcyCode.value;
    return SingleChildScrollView(
        child:
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Text('Expense: ${expense.description}',
          style: Theme.of(context).textTheme.titleSmall),
      Text(
          '${DateFormat('d MMM yyyy').format(expense.date)} · ${formatTransactionDisplayAmount(expense)}'),
      const SizedBox(height: 12),
      Text('Income / repayment: ${income.description}',
          style: Theme.of(context).textTheme.titleSmall),
      Text(
          '${DateFormat('d MMM yyyy').format(income.date)} · ${formatTransactionDisplayAmount(income)}'),
      const SizedBox(height: 20),
      TextField(
        controller: _amount,
        enabled: !_saving,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        inputFormatters: [DecimalTextInputFormatter()],
        decoration: InputDecoration(labelText: 'Amount to link ($code)'),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => _save(),
      ),
      const SizedBox(height: 12),
      Text(
          '${formatAmount(math.max(0, amount))} will be excluded from both income and expenses.'),
      const SizedBox(height: 8),
      Text(
          'Remaining expense: ${formatAmount(math.max(0, expense.reportAmountMinor - amount))}\nRemaining income: ${formatAmount(math.max(0, income.reportAmountMinor - amount))}',
          style: TextStyle(color: p.textSecondary)),
      if (_saveError != null)
        Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(_saveError!, style: TextStyle(color: p.coral))),
      const SizedBox(height: 20),
      FilledButton(
        onPressed: _saving ? null : AppHaptics.wrap(_save),
        child: _saving
            ? Row(mainAxisSize: MainAxisSize.min, children: [
                SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Theme.of(context).colorScheme.onPrimary)),
                const SizedBox(width: 8),
                const Text('Linking…')
              ])
            : const Text('Link transactions'),
      ),
    ]));
  }
}
