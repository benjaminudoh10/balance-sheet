import 'package:balance_sheet/controllers/investment_controller.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/investment_operations.dart' as inv;
import 'package:balance_sheet/models/other_asset_line_item.dart';
import 'package:balance_sheet/models/other_investment.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';

import '../helpers/database_test_setup.dart';

class _FailingRefreshController extends InvestmentController {
  final readError = Exception('Could not read investments');

  @override
  Future<void> reloadOtherInvestments() async => throw readError;
}

void main() {
  setUpAll(initializeSqfliteFfiForTests);
  setUp(resetAppDatabaseFile);
  tearDownAll(() => AppDb().closeForTesting());

  test('other asset changes refresh totals without rebuilding stock data',
      () async {
    final controller = InvestmentController();
    final holdingId = await inv.insertInvestmentHolding(ticker: 'TEST');
    final date = DateTime(2026, 1, 1).millisecondsSinceEpoch;
    await inv.insertInvestmentLot(
      holdingId: holdingId,
      occurredAtMs: date,
      quantityDelta: 2,
      purchasePriceMinorPerShare: 500,
    );
    await inv.insertInvestmentPricePoint(
      holdingId: holdingId,
      asOfDayYyyymmdd: 20260101,
      priceMinorPerShare: 500,
    );
    await controller.reload();
    expect(controller.stocksTotalMinor.value, 1000);
    final stockRow = controller.rowByHoldingId[holdingId];
    final history = controller.portfolioHistory.toList();
    final stockUpdates = <Object>[];
    final subscriptions = [
      controller.holdings.listen(stockUpdates.add),
      controller.rowByHoldingId.listen(stockUpdates.add),
      controller.portfolioHistory.listen(stockUpdates.add),
      controller.loading.listen(stockUpdates.add),
    ];
    addTearDown(() async {
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    });

    Future<void> expectTotals(int total) async {
      expect(controller.otherInvestmentsTotalMinor.value, total);
      expect(await inv.getOtherInvestmentsTotalLcyMinor(), total);
      expect(controller.netWorthMinor(2000), 3000 + total);
      expect(controller.stocksTotalMinor.value, 1000);
      expect(controller.rowByHoldingId[holdingId], same(stockRow));
      expect(controller.portfolioHistory, history);
      expect(stockUpdates, isEmpty);
    }

    await controller.addOtherInvestment(label: 'Savings', entryIsFcy: false);
    final savingsId = controller.otherInvestments.single.id;
    await expectTotals(0);
    await controller.addOtherAssetLineItem(
      assetId: savingsId,
      description: 'Deposit',
      amountMinor: 10000,
      entryIsFcy: false,
      entryAmountMinor: 10000,
      occurredAtMs: date,
    );
    expect(controller.otherInvestments.single.valueLcyMinor, 10000);
    await expectTotals(10000);

    // A second asset verifies the aggregate includes every refreshed row.
    await controller.addOtherInvestment(label: 'Cash', entryIsFcy: true);
    final cashId = controller.otherInvestments.last.id;
    await controller.addOtherAssetLineItem(
      assetId: cashId,
      description: 'Withdrawal',
      amountMinor: -2500,
      entryIsFcy: true,
      entryAmountMinor: -500,
      occurredAtMs: date,
    );
    expect(controller.otherInvestments.last.entryMinor, -500);
    await expectTotals(7500);

    final deposit = (await controller.getLineItemsForAsset(savingsId)).single;
    await controller.updateOtherAssetLineItem(OtherAssetLineItem(
      id: deposit.id,
      assetId: savingsId,
      description: 'Corrected deposit',
      amountMinor: 12000,
      entryCurrency: 'lcy',
      entryAmountMinor: 12000,
      occurredAtMs: deposit.occurredAtMs,
      createdAtMs: deposit.createdAtMs,
    ));
    expect(controller.otherInvestments.first.valueLcyMinor, 12000);
    await expectTotals(9500);

    final savings = controller.otherInvestments.first;
    await controller.updateOtherInvestment(OtherInvestment(
      id: savings.id,
      label: 'Emergency savings',
      valueLcyMinor: savings.valueLcyMinor,
      entryCurrency: savings.entryCurrency,
      entryMinor: savings.entryMinor,
      sortOrder: savings.sortOrder,
      updatedAtMs: savings.updatedAtMs,
    ));
    expect(controller.otherInvestments.first.label, 'Emergency savings');
    await expectTotals(9500);

    await controller.deleteOtherAssetLineItem(deposit.id, savingsId);
    expect(await controller.getLineItemsForAsset(savingsId), isEmpty);
    expect(controller.otherInvestments.first.valueLcyMinor, 0);
    await expectTotals(-2500);

    await controller.deleteOtherInvestment(cashId);
    expect(controller.otherInvestments.single.id, savingsId);
    expect(await controller.getLineItemsForAsset(cashId), isEmpty);
    await expectTotals(0);
    await controller.deleteOtherInvestment(savingsId);
    expect(controller.otherInvestments, isEmpty);
    await expectTotals(0);
  });

  test('asset write remains persisted when its refresh fails', () async {
    final controller = _FailingRefreshController();
    await expectLater(
      controller.addOtherInvestment(label: 'Savings', entryIsFcy: false),
      throwsA(isA<OtherInvestmentsRefreshException>()
          .having((error) => error.cause, 'cause', same(controller.readError))),
    );
    expect((await inv.listOtherInvestments()).single.label, 'Savings');
  });

  test('entry write remains persisted when its refresh fails', () async {
    final controller = _FailingRefreshController();
    final assetId =
        await inv.insertOtherInvestment(label: 'Savings', entryCurrency: 'lcy');
    await expectLater(
      controller.addOtherAssetLineItem(
        assetId: assetId,
        description: 'Deposit',
        amountMinor: 10000,
        entryIsFcy: false,
        entryAmountMinor: 10000,
        occurredAtMs: DateTime(2026, 1, 1).millisecondsSinceEpoch,
      ),
      throwsA(isA<OtherInvestmentsRefreshException>()),
    );
    expect(
        (await inv.listOtherAssetLineItems(assetId)).single.amountMinor, 10000);
    expect(await inv.getOtherInvestmentsTotalLcyMinor(), 10000);
  });

  test('failed entry writes are not reported as successful writes', () async {
    final controller = _FailingRefreshController();
    await expectLater(
      controller.addOtherAssetLineItem(
        assetId: 999,
        description: 'Missing asset',
        amountMinor: 10000,
        entryIsFcy: false,
        entryAmountMinor: 10000,
        occurredAtMs: DateTime(2026, 1, 1).millisecondsSinceEpoch,
      ),
      throwsA(isA<DatabaseException>()),
    );
    expect(await inv.listOtherAssetLineItems(999), isEmpty);
  });
}
