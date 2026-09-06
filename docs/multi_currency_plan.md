# Multi-Currency Entry + Daily FX Sync (LCY Canonical)

## Summary
- Keep default `LCY` and `FCY` in Settings, but allow transaction entry in **any supported fiat currency**.
- Keep ledger canonical in `LCY` minor units for totals/reporting, but **lock conversion at entry time** (historical values never drift).
- Fetch FX rates daily in background for currencies the user has used in transactions (plus current `LCY`/`FCY`).
- Migrate legacy `fcy/lcy` rows forward without data loss, using current FCY as inferred mapping for old `fcy` rows.

## Implementation Changes
- **Data model / schema**
  - Add per-transaction immutable FX fields: `entry_currency_code`, `entry_amount_minor`, `applied_rate_to_lcy`, `rate_as_of_ms`, `rate_source`, `rate_inferred`.
  - Keep existing `amount` as canonical `LCY` minor.
  - Keep legacy `entryCurrency`/`entryAmount` readable during transition, but write new fields for all new/edited rows.
  - Add `fx_rates` table keyed by `(base_currency_code, quote_currency_code, as_of_date)` for cached daily rates.
- **Controller/domain API changes**
  - Replace boolean `entryIsFcy` assumptions with `entryCurrencyCode` across transaction entry/display logic.
  - Add conversion API that accepts `(fromCode, toCode, amountMinor, asOfDate)` and returns rounded minor units + applied rate metadata.
  - Track “used currencies” from distinct transaction `entry_currency_code` set (and include current defaults) for sync target list.
- **UI behavior**
  - Transaction amount currency selector becomes: `LCY`, `FCY`, and “Other currency…” picker.
  - On save: resolve rate for `entryCurrency -> LCY`, compute canonical `amount`, and persist rate snapshot.
  - On detail/list views: show entered amount in original currency code; show canonical LCY amount from stored `amount`.
- **Background sync**
  - Register a dedicated daily FX refresh task (idempotent, safe if delayed/skipped).
  - Refresh rates for tracked fiat currencies to LCY (and optionally FCY pairs needed for display), using last-known value if provider returns no daily quote (weekend/holiday).

## Backward Compatibility
- **DB migration**
  - Bump schema version and backfill new fields for existing rows:
    - legacy `entryCurrency='lcy'` → `entry_currency_code = current LCY`, `applied_rate_to_lcy = 1`.
    - legacy `entryCurrency='fcy'` → `entry_currency_code = current FCY`, `applied_rate_to_lcy = current manual rate`, `rate_inferred = true`.
  - Preserve existing `amount` and existing row IDs/timestamps.
- **Backup/import**
  - Extend backup payload for new transaction FX fields and `fx_rates` cache.
  - Import path accepts both old and new payloads; old backups populate inferred metadata the same way as DB migration.
- **Display safety**
  - Legacy/inferred rows show a subtle “inferred rate/currency” hint in detail view (not noisy in list view).

## Gotchas & Other Concerns (Concrete)
- **Historical drift risk**: solved by locked entry rate.  
  Example: March EUR expense remains unchanged even after September EUR rate updates.
- **Legacy ambiguity cannot be fully recovered**: old `fcy` rows never stored real ISO code.  
  Example: if user switched FCY from USD to EUR in past, old rows are mapped to current FCY and marked inferred.
- **Precision pitfalls**: app currently assumes 2 decimals; fiat-only v1 should enforce/normalize fiat minor units consistently.
- **Background execution reliability**: “daily” is best-effort; app-open refresh should also trigger if last FX update is stale.
- **Provider failures/rate gaps**: define fallback order: exact day → latest prior cached day → block save with actionable error if none.

## Test Plan
- Migration tests: legacy `lcy/fcy` rows backfill correctly; inferred flag set for old `fcy`.
- Transaction save tests: selected non-default currency stores immutable rate snapshot and correct LCY canonical amount.
- UI tests: selector supports defaults + other fiat picker; edit flow preserves original currency code and entry amount.
- Sync tests: tracked currency set derived correctly; stale/missing-day fallback works; no duplicate inserts for same day/pair.
- Backup roundtrip tests: old format import still works; new format preserves all FX metadata.
- Regression tests: existing LCY/FCY-only flows continue to pass unchanged where expected.

## Assumptions (Locked Defaults)
- Historical policy: **Lock at Entry**.
- Legacy mapping: **Infer old `fcy` rows from current FCY + current manual rate at migration time**, marked inferred.
- Rate scope v1: **Fiat-only auto-fetch** (crypto not part of v1 FX pipeline).
