import 'package:balance_sheet/controllers/transaction_controller.dart';
import 'package:balance_sheet/dialogs/transaction_actions.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/theme/app_palette.dart';
import 'package:balance_sheet/utils/app_haptics.dart';
import 'package:flutter/material.dart';
import 'package:flutter_slidable/flutter_slidable.dart';
import 'package:get/get.dart';

/// Shared saving state for the list action and transaction details action.
class TransactionDuplicateAction extends StatelessWidget {
  const TransactionDuplicateAction({
    super.key,
    required this.transaction,
    this.slidable = false,
  });

  final Transaction transaction;
  final bool slidable;

  @override
  Widget build(BuildContext context) {
    if (transaction.deletedAt != null) return const SizedBox.shrink();
    final TransactionController controller = Get.find();
    final AppPalette p = AppPalette.of(context);
    return Obx(() {
      final bool busy = controller.duplicatingTransaction.value;
      final Widget icon = busy
          ? SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(
                  strokeWidth: 2, color: p.textPrimary),
            )
          : const Icon(Icons.copy_rounded);
      if (slidable) {
        return CustomSlidableAction(
          autoClose: false,
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          backgroundColor: p.surfaceElevated,
          foregroundColor: p.textPrimary,
          borderRadius: BorderRadius.circular(12),
          onPressed: busy
              ? null
              : (actionContext) async {
                  AppHaptics.light();
                  await duplicateTransactionNow(transaction);
                  if (actionContext.mounted) {
                    await Slidable.of(actionContext)?.close();
                  }
                },
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              icon,
              const SizedBox(height: 4),
              Text(busy ? 'Copying…' : 'Duplicate', maxLines: 1),
            ],
          ),
        );
      }
      return IconButton(
        tooltip: busy ? 'Copying transaction…' : 'Duplicate transaction',
        icon: icon,
        color: p.textPrimary,
        onPressed: busy
            ? null
            : AppHaptics.wrap(() => duplicateTransactionNow(transaction)),
      );
    });
  }
}
