import 'package:balance_sheet/constants/db.dart';
import 'package:balance_sheet/database/db.dart';
import 'package:balance_sheet/database/operations.dart' as db;
import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/contact.dart';
import 'package:balance_sheet/models/tag.dart';
import 'package:balance_sheet/models/transaction.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart' hide Transaction;

import '../helpers/database_test_setup.dart';

void main() {
  setUpAll(initializeSqfliteFfiForTests);
  setUp(resetAppDatabaseFile);
  tearDownAll(() => AppDb().closeForTesting());

  Future<Transaction> seed({
    TransactionType type = TransactionType.expenditure,
    bool fcy = false,
    bool withLinks = true,
  }) async {
    final contactId =
        withLinks ? await db.addContact(Contact(name: 'Shop')) : 0;
    final tags = withLinks
        ? [
            Tag(id: await db.addTag('Recurring'), name: 'Recurring'),
            Tag(id: await db.addTag('Household'), name: 'Household'),
          ]
        : <Tag>[];
    final source = Transaction(
      description: 'Original entry',
      type: type,
      amount: 12345,
      date: DateTime(2020, 1, 2, 9, 30),
      category: type == TransactionType.income ? 'salary' : 'food',
      contactId: contactId,
      entryIsFcy: fcy,
      entryAmountMinor: fcy ? 789 : 12345,
      tags: tags,
    );
    source.id = await db.addTransaction(source);
    return source;
  }

  for (final type in TransactionType.values) {
    for (final fcy in [false, true]) {
      test(
          'copies $type in ${fcy ? 'FCY' : 'LCY'} with links and a new timestamp',
          () async {
        final source = await seed(type: type, fcy: fcy);
        final original = (await db.getTransactionById(source.id))!.toJson();
        final before = DateTime.now().millisecondsSinceEpoch;
        final copy = (await db.duplicateTransaction(source.id))!;
        final after = DateTime.now().millisecondsSinceEpoch;
        expect(copy.id, isNot(source.id));
        expect(
            copy.date.millisecondsSinceEpoch, inInclusiveRange(before, after));
        final persisted = (await db.getTransactionById(copy.id))!;
        final copiedFields = persisted.toJson()
          ..remove('id')
          ..remove('date');
        final originalFields = Map<String, dynamic>.from(original)
          ..remove('id')
          ..remove('date');
        expect(copiedFields, originalFields);
        expect((await db.getTransactionById(source.id))!.toJson(), original);
        expect(await db.getAllTransactions(0, 0), hasLength(2));
      });
    }
  }

  test('copies transactions without a contact or tags', () async {
    final source = await seed(withLinks: false);
    final copy = (await db.duplicateTransaction(source.id))!;
    expect(copy.contactId, 0);
    expect(copy.tags, isEmpty);
    expect(copy.deletedAt, isNull);
  });

  test('reads the latest saved values instead of a stale list snapshot',
      () async {
    final source = await seed();
    final updated = Transaction(
      id: source.id,
      description: 'Edited after opening list',
      type: source.type,
      amount: 90000,
      date: source.date,
      category: source.category,
      contactId: 0,
      tags: [source.tags.last],
    );
    await db.updateTransaction(updated);
    final copy = (await db.duplicateTransaction(source.id))!;
    expect(copy.description, updated.description);
    expect(copy.amount, 90000);
    expect(copy.contactId, 0);
    expect(copy.tags, [source.tags.last]);
  });

  test(
      'rejects trashed and permanently deleted sources without creating a copy',
      () async {
    final source = await seed();
    await db.moveTransactionToTrash(source.id);
    expect(await db.duplicateTransaction(source.id), isNull);
    expect(await db.getAllTransactions(0, 0), isEmpty);
    expect(await db.getTrashedTransactions(), hasLength(1));
    await db.permanentlyDeleteTransaction(source.id);
    expect(await db.duplicateTransaction(source.id), isNull);
    expect(await db.getAllTransactions(0, 0), isEmpty);
  });

  test('rolls back the copied row if saving its tags fails', () async {
    final source = await seed();
    final database = await AppDb().db;
    await database.execute('''
      CREATE TRIGGER fail_copy_tag BEFORE INSERT ON ${DBConstants.TRANSACTION_TAG}
      BEGIN SELECT RAISE(ABORT, 'Tag write failed'); END
    ''');
    await expectLater(
        db.duplicateTransaction(source.id), throwsA(isA<DatabaseException>()));
    expect((await db.getAllTransactions(0, 0)).single.id, source.id);
    expect((await db.getTransactionById(source.id))!.tags, source.tags);
  });
}
