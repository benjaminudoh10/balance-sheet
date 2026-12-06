import 'dart:convert';

import 'package:balance_sheet/backup/backup_service.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/transaction_link_operations.dart'
    as links;
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_storage/get_storage.dart';

import '../helpers/database_test_setup.dart';
import '../helpers/path_provider_mock.dart';

void main() {
  setUpAll(() async {
    initializeSqfliteFfiForTests();
    setupPathProviderMock();
    await GetStorage.init();
  });
  setUp(resetAppDatabaseFile);
  tearDownAll(() => AppDb().closeForTesting());

  Future<({int loan, int refund})> seed() async {
    Future<int> add(bool income) => db.addTransaction(Transaction(
        description: income ? 'Refund' : 'Loan',
        type: income ? TransactionType.income : TransactionType.expenditure,
        amount: income ? 4000 : 10000,
        date: DateTime(2024, 1, 1),
        category: 'misc',
        contactId: 0));
    final loan = await add(false);
    final refund = await add(true);
    await links.linkTransactions(loan, refund, 4000);
    return (loan: loan, refund: refund);
  }

  for (final paused in [false, true]) {
    test(
        'backup roundtrip preserves ${paused ? 'paused' : 'active'} links and allocations',
        () async {
      final ids = await seed();
      if (paused) await db.moveTransactionToTrash(ids.refund);
      final raw = await BackupService.exportJsonString();
      final before = jsonDecode(raw) as Map<String, dynamic>;
      expect(before['transactionLinks'], hasLength(1));
      await resetAppDatabaseFile();
      await BackupService.importFromJsonString(raw);
      final after = jsonDecode(await BackupService.exportJsonString())
          as Map<String, dynamic>;
      expect(after['transactionLinks'], before['transactionLinks']);
      expect(after['transactions'], before['transactions']);
      final loan = (await db.getTransactionById(ids.loan))!;
      expect(loan.linkedAmountMinor, 4000);
      expect(loan.reportAmountMinor, paused ? 10000 : 6000);
      expect(
          (await links.getTransactionLinks(ids.loan)).single.active, !paused);
      if (paused) {
        await db.restoreTransactionFromTrash(ids.refund);
        expect(
            (await db.getTransactionById(ids.loan))!.reportAmountMinor, 6000);
      }
    });
  }

  test('older backups without links restore unadjusted records', () async {
    final ids = await seed();
    final payload = jsonDecode(await BackupService.exportJsonString())
        as Map<String, dynamic>;
    payload.remove('transactionLinks');
    payload['dbSchemaVersion'] = 5;
    await BackupService.importFromJsonString(jsonEncode(payload));
    expect(await links.getTransactionLinks(ids.loan), isEmpty);
    expect(await db.getExpenseForTimePeriod(0, 0),
        {'expenses': 10000, 'income': 4000});
  });

  for (final corruption in [
    'overallocated',
    'missing transaction',
    'wrong type',
    'duplicate link',
    'invalid amount'
  ]) {
    test('rejects $corruption atomically without replacing existing data',
        () async {
      final ids = await seed();
      final raw = await BackupService.exportJsonString();
      final payload = jsonDecode(raw) as Map<String, dynamic>;
      final list = payload['transactionLinks'] as List<dynamic>;
      final link = list.single as Map<String, dynamic>;
      switch (corruption) {
        case 'overallocated':
          link['amount_minor'] = 20000;
        case 'missing transaction':
          link['income_id'] = 9999;
        case 'wrong type':
          final id = link['expense_id'];
          link['expense_id'] = link['income_id'];
          link['income_id'] = id;
        case 'duplicate link':
          list.add({...link, 'id': 2});
        case 'invalid amount':
          link['amount_minor'] = 'bad';
      }
      (payload['transactions'] as List).first['description'] =
          'Must not be imported';
      await expectLater(BackupService.importFromJsonString(jsonEncode(payload)),
          throwsA(isA<BackupException>()));
      expect((await db.getTransactionById(ids.loan))!.description, 'Loan');
      expect((await db.getTransactionById(ids.loan))!.reportAmountMinor, 6000);
      final after = jsonDecode(await BackupService.exportJsonString())
          as Map<String, dynamic>;
      expect(after['transactionLinks'],
          (jsonDecode(raw) as Map)['transactionLinks']);
    });
  }
}
