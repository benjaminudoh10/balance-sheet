import 'package:balance_sheet/enums.dart';
import 'package:balance_sheet/models/tag.dart';

class Transaction {
  Transaction({
    this.id = 0,
    required this.description,
    required this.type,
    required this.amount,
    required this.date,
    required this.category,
    required this.contactId,
    this.entryIsFcy = false,
    this.entryAmountMinor = 0,
    this.entryCurrencyCode = '',
    this.appliedRateToLcy,
    this.rateAsOfMs,
    this.rateSource = '',
    this.rateInferred = false,
    this.deletedAt,
    this.tags = const [],
  });

  @override
  String toString() {
    return "${toJson()}";
  }

  int id;
  final String description;
  final TransactionType type;

  /// Canonical value in **LCY minor units** (for sums and balance).
  final int amount;
  final DateTime date;
  final String category;
  final int contactId;

  /// When true, the user entered [entryAmountMinor] in FCY; [amount] is the LCY equivalent.
  final bool entryIsFcy;

  /// Minor units in the **entry** currency (LCY or FCY) for display on line items.
  final int entryAmountMinor;

  /// ISO-like code for the entered currency (e.g. `USD`, `KES`, `NGN`).
  final String entryCurrencyCode;

  /// Snapshot rate used at save-time to convert entry amount into canonical LCY.
  final double? appliedRateToLcy;

  /// Timestamp (ms) when [appliedRateToLcy] was sourced.
  final int? rateAsOfMs;

  /// Provider/source identifier (manual/settings/api provider key).
  final String rateSource;

  /// True when rate/code was inferred for legacy data.
  final bool rateInferred;

  /// Timestamp in milliseconds when the transaction was moved to trash.
  /// Null if the transaction is active.
  final DateTime? deletedAt;

  final List<Tag> tags;

  Map<String, dynamic> toJson() {
    return {
      "id": id,
      "description": description,
      "type": type == TransactionType.income ? "income" : "expenditure",
      "amount": amount,
      "date": date.millisecondsSinceEpoch,
      "category": category,
      "contactId": contactId,
      "entryCurrency": entryIsFcy ? "fcy" : "lcy",
      "entryAmount": entryAmountMinor,
      "entryCurrencyCode": entryCurrencyCode,
      "appliedRateToLcy": appliedRateToLcy,
      "rateAsOfMs": rateAsOfMs,
      "rateSource": rateSource,
      "rateInferred": rateInferred ? 1 : 0,
      "deletedAt": deletedAt?.millisecondsSinceEpoch,
      "tags": tags.map((t) => t.toJson()).toList(),
    };
  }

  factory Transaction.fromJson(Map<String, dynamic> data) {
    final dynamic rawContact = data['contactId'];
    final int contactId = rawContact is int
        ? rawContact
        : rawContact is num
            ? rawContact.toInt()
            : int.tryParse('$rawContact') ?? 0;
    final int amount = data['amount'] as int? ?? 0;
    final String? ec = data['entryCurrency'] as String?;
    final bool isFcy = ec == 'fcy';
    final int rawEntry = data['entryAmount'] as int? ?? 0;
    final String entryCode =
        (data['entryCurrencyCode'] as String? ?? '').trim();
    final Object? rawRate = data['appliedRateToLcy'];
    final double? appliedRate = rawRate is num
        ? rawRate.toDouble()
        : (rawRate is String ? double.tryParse(rawRate) : null);
    final int? rateAsOfMs = data['rateAsOfMs'] is int
        ? data['rateAsOfMs'] as int
        : (data['rateAsOfMs'] is num
            ? (data['rateAsOfMs'] as num).toInt()
            : int.tryParse('${data['rateAsOfMs'] ?? ''}'));
    final String source = (data['rateSource'] as String? ?? '').trim();
    final Object? rawInferred = data['rateInferred'];
    final bool inferred = rawInferred == true ||
        rawInferred == 1 ||
        '$rawInferred'.toLowerCase() == 'true';

    final int? rawDeletedAt = data['deletedAt'] as int?;

    final List<dynamic>? rawTags = data['tags'] as List<dynamic>?;
    final List<Tag> tags = rawTags != null
        ? rawTags.map((t) => Tag.fromJson(t as Map<String, dynamic>)).toList()
        : [];

    return Transaction(
      id: data['id'] as int? ?? 0,
      amount: amount,
      description: data['description'] as String? ?? '',
      type: data['type'] == "income"
          ? TransactionType.income
          : TransactionType.expenditure,
      date: DateTime.fromMillisecondsSinceEpoch(data['date'] as int? ?? 0),
      category: data['category'] as String? ?? '',
      contactId: contactId,
      entryIsFcy: isFcy,
      entryAmountMinor: isFcy ? rawEntry : amount,
      entryCurrencyCode: entryCode,
      appliedRateToLcy: appliedRate,
      rateAsOfMs: rateAsOfMs,
      rateSource: source,
      rateInferred: inferred,
      deletedAt: rawDeletedAt != null
          ? DateTime.fromMillisecondsSinceEpoch(rawDeletedAt)
          : null,
      tags: tags,
    );
  }
}
