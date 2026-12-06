import 'package:balance_sheet/constants/db.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/database/transaction_link_operations.dart'
    as links;
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/contact.dart';
import 'package:balance_sheet/models/tag.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:balance_sheet/models/transaction_link.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers/database_test_setup.dart';

void main() {
  setUpAll(initializeSqfliteFfiForTests);
  setUp(resetAppDatabaseFile);
  tearDownAll(() => AppDb().closeForTesting());

  Future<Transaction> add(int amount,
      {bool income = false,
      String description = 'Loan',
      DateTime? date,
      int contactId = 0,
      bool fcy = false,
      List<Tag> tags = const []}) async {
    final t = Transaction(
        description: description,
        type: income ? TransactionType.income : TransactionType.expenditure,
        amount: amount,
        date: date ?? DateTime(2024, income ? 2 : 1, 2),
        category: income ? 'salary' : 'food',
        contactId: contactId,
        entryIsFcy: fcy,
        entryAmountMinor: fcy ? amount ~/ 100 : amount,
        tags: tags);
    t.id = await db.addTransaction(t);
    return t;
  }

  Future<Transaction> read(Transaction t) async =>
      (await db.getTransactionById(t.id))!;

  test(
      'partial linking adjusts reports across dates and filters, preserving records and cash',
      () async {
    final cid = await db.addContact(Contact(name: 'Alice'));
    final tags = [
      Tag(id: await db.addTag('Loan'), name: 'Loan'),
      Tag(id: await db.addTag('Personal'), name: 'Personal')
    ];
    final loan = await add(10000, contactId: cid, fcy: true, tags: tags);
    final refund = await add(4000,
        income: true, description: 'Refund', date: DateTime.now());
    final linkId = await links.linkTransactions(loan.id, refund.id, 4000);
    final updated = await read(loan);
    expect(updated.toJson(), loan.toJson());
    expect((await read(refund)).toJson(), refund.toJson());
    expect(updated.reportAmountMinor, 6000);
    expect(updated.availableToLinkMinor, 6000);
    expect((await read(refund)).reportAmountMinor, 0);
    expect(await db.getBalances(), -6000);
    expect((await db.getTodayBalances())['income'], 4000);
    expect(await db.getExpenseForTimePeriod(0, 0),
        {'expenses': 6000, 'income': 0});
    final january = db.calendarMonthEpochRange(2024, 1);
    expect(
        await db.getExpenseForTimePeriod(january.startMs, january.endMs,
            category: 'food', contactId: cid, tagIds: [tags.first.id]),
        {'expenses': 6000, 'income': 0});
    expect(await db.getExpenseTotalsByCategory(january.startMs, january.endMs),
        {'food': 6000});
    expect(
        await db.getExpenditureTotalsByContact(january.startMs, january.endMs),
        {cid: 6000});
    expect(
        await db.getExpenditureTotalFiltered(january.startMs, january.endMs,
            categoryKey: 'food', contactId: cid, tagId: tags.first.id),
        6000);
    expect(
        (await db.getAllTransactions(0, 0,
            tagIds: tags.map((t) => t.id).toList())),
        hasLength(1));
    final relation = (await links.getTransactionLinks(loan.id)).single;
    expect(relation.linkId, linkId);
    expect(relation.transaction.id, refund.id);
    expect(relation.amountMinor, 4000);
    expect(relation.active, isTrue);
  });

  test(
      'multiple repayments fully offset a loan, and unlink restores only its matched amount',
      () async {
    final loan = await add(10000);
    final first = await add(4000, income: true);
    final second = await add(7000, income: true);
    final firstLink = await links.linkTransactions(first.id, loan.id, 4000);
    await links.linkTransactions(loan.id, second.id, 6000);
    expect(await db.getExpenseForTimePeriod(0, 0),
        {'expenses': 0, 'income': 1000});
    expect(await db.getBalances(), 1000);
    expect(
        await db.getExpenseTotalsByCategory(
            1, DateTime.now().millisecondsSinceEpoch),
        isEmpty);
    expect(
        await db.getTopExpenditures(
            1, DateTime.now().millisecondsSinceEpoch, 5),
        isEmpty);
    await links.unlinkTransactions(firstLink, loan.id);
    expect(await db.getExpenseForTimePeriod(0, 0),
        {'expenses': 4000, 'income': 5000});
    expect((await read(loan)).availableToLinkMinor, 4000);
    expect((await read(first)).availableToLinkMinor, 4000);
  });

  test(
      'guards missing, same-type, self, duplicate, nonpositive and excessive allocations',
      () async {
    final loan = await add(10000);
    final otherLoan = await add(10000);
    final refund = await add(6000, income: true);
    for (final invalid in [
      (loan.id, loan.id, 1),
      (loan.id, otherLoan.id, 1),
      (loan.id, 9999, 1),
      (loan.id, refund.id, 0),
      (loan.id, refund.id, -1),
      (loan.id, refund.id, 6001),
    ]) {
      await expectLater(
          links.linkTransactions(invalid.$1, invalid.$2, invalid.$3),
          throwsA(isA<TransactionLinkException>()));
    }
    await links.linkTransactions(loan.id, refund.id, 3000);
    await expectLater(links.linkTransactions(loan.id, refund.id, 1000),
        throwsA(isA<TransactionLinkException>()));
    expect((await read(loan)).linkedAmountMinor, 3000);
    expect((await read(refund)).linkedAmountMinor, 3000);
  });

  test('concurrent linking cannot allocate the same remaining principal twice',
      () async {
    final loan = await add(10000);
    final a = await add(7000, income: true);
    final b = await add(7000, income: true);
    final outcomes = await Future.wait([a, b].map((refund) async {
      try {
        await links.linkTransactions(loan.id, refund.id, 7000);
        return true;
      } on TransactionLinkException {
        return false;
      }
    }));
    expect(outcomes.where((ok) => ok), hasLength(1));
    expect((await read(loan)).linkedAmountMinor, 7000);
  });

  test(
      'Trash pauses links and reserves capacity, restore resumes, permanent deletion releases it',
      () async {
    final loan = await add(10000);
    final refund = await add(4000, income: true);
    await links.linkTransactions(loan.id, refund.id, 4000);
    await db.moveTransactionToTrash(refund.id);
    expect((await read(loan)).reportAmountMinor, 10000);
    expect((await read(loan)).availableToLinkMinor, 6000);
    expect((await links.getTransactionLinks(loan.id)).single.active, isFalse);
    final another = await add(7000, income: true);
    await expectLater(links.linkTransactions(loan.id, another.id, 7000),
        throwsA(isA<TransactionLinkException>()));
    await expectLater(links.linkTransactions(loan.id, refund.id, 100),
        throwsA(isA<TransactionLinkException>()));
    await db.restoreTransactionFromTrash(refund.id);
    expect((await read(loan)).reportAmountMinor, 6000);
    await db.moveTransactionToTrash(loan.id);
    expect((await read(refund)).reportAmountMinor, 4000);
    await db.restoreTransactionFromTrash(loan.id);
    expect((await read(refund)).reportAmountMinor, 0);
    await db.permanentlyDeleteTransaction(refund.id);
    expect((await read(loan)).linkedAmountMinor, 0);
    expect(await links.getTransactionLinks(loan.id), isEmpty);
  });

  test(
      'editing a linked transaction respects reserved amounts, including paused links',
      () async {
    final loan = await add(10000);
    final refund = await add(4000, income: true);
    final id = await links.linkTransactions(loan.id, refund.id, 4000);
    await db.moveTransactionToTrash(refund.id);
    Transaction changed(int amount, TransactionType type) => Transaction(
        id: loan.id,
        description: loan.description,
        type: type,
        amount: amount,
        date: loan.date,
        category: loan.category,
        contactId: 0);
    await expectLater(db.updateTransaction(changed(3000, loan.type)),
        throwsA(isA<TransactionLinkException>()));
    await expectLater(
        db.updateTransaction(changed(10000, TransactionType.income)),
        throwsA(isA<TransactionLinkException>()));
    await db.updateTransaction(changed(12000, loan.type));
    await db.restoreTransactionFromTrash(refund.id);
    expect((await read(loan)).reportAmountMinor, 8000);
    await links.unlinkTransactions(id, loan.id);
    await db.updateTransaction(changed(3000, loan.type));
    expect((await read(loan)).amount, 3000);
  });

  test('duplicating copies the original amount and tags but never its links',
      () async {
    final loan = await add(10000,
        tags: [Tag(id: await db.addTag('Loan'), name: 'Loan')]);
    final refund = await add(10000, income: true);
    await links.linkTransactions(loan.id, refund.id, 10000);
    final copy = (await db.duplicateTransaction(loan.id))!;
    expect(copy.amount, 10000);
    expect(copy.tags, loan.tags);
    expect((await read(copy)).linkedAmountMinor, 0);
    expect(await links.getTransactionLinks(copy.id), isEmpty);
    expect((await read(loan)).reportAmountMinor, 0);
  });

  test(
      'candidate search spans history, prioritizes contacts, paginates and escapes search text',
      () async {
    final cid = await db.addContact(Contact(name: 'Alice'));
    final loan = await add(10000, contactId: cid);
    final old = await add(1000,
        income: true,
        contactId: cid,
        description: 'Old 100% refund',
        date: DateTime(2000));
    final tagged = await add(1000, income: true, description: 'Already linked');
    final trashed = await add(1000, income: true, description: 'Trashed');
    await links.linkTransactions(loan.id, tagged.id, 100);
    await db.moveTransactionToTrash(trashed.id);
    for (int i = 0; i < 55; i++) {
      await add(1000, income: true, description: 'New repayment $i');
    }
    final first = await links.searchTransactionLinkCandidates(loan.id);
    expect(first, hasLength(50));
    expect(first.first.transaction.id, old.id);
    final next =
        await links.searchTransactionLinkCandidates(loan.id, offset: 50);
    expect(next, hasLength(6));
    expect([...first, ...next].map((c) => c.transaction.id).toSet(),
        hasLength(56));
    expect(
        (await links.searchTransactionLinkCandidates(loan.id, query: 'alice'))
            .single
            .transaction
            .id,
        old.id);
    expect(
        (await links.searchTransactionLinkCandidates(loan.id, query: '100%'))
            .single
            .transaction
            .id,
        old.id);
    expect(
        await links.searchTransactionLinkCandidates(loan.id, query: 'missing'),
        isEmpty);
  });

  test('upgrades a version 5 database without changing existing transactions',
      () async {
    final loan = await add(10000);
    final database = await AppDb().db;
    await database.execute('DROP VIEW ${DBConstants.TRANSACTION_REPORTING}');
    await database.execute('DROP TABLE ${DBConstants.TRANSACTION_LINK}');
    await database.execute('PRAGMA user_version = 5');
    await AppDb().closeForTesting();
    expect((await read(loan)).toJson(), loan.toJson());
    expect(
        (await (await AppDb().db).rawQuery('PRAGMA user_version'))
            .single['user_version'],
        6);
    final refund = await add(10000, income: true);
    await links.linkTransactions(loan.id, refund.id, 10000);
    expect((await read(loan)).reportAmountMinor, 0);
  });
}
