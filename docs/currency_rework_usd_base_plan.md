# Currency Rework Design — USD-Base Rates, LCY Display, Locked History

## 1) Goal
Rebuild currency handling so the app no longer depends on the LCY/FCY pair model for entry.

### Product intent (locked)
- Remove LCY/FCY toggle behavior from transaction entry.
- Use **USD as the FX base** for all rate retrieval and conversions.
- Keep one app-level **default display currency** (today’s LCY concept), used as primary currency across balances/reports.
- Transaction entry UI shows:
  1. Most-used currency #1
  2. Most-used currency #2
  3. `Other` picker
- Keep automatic fetch + fallback.
- Keep historical behavior as **locked-at-entry** (no retroactive drift when rates change).
- Reports show display currency by default, with USD as base/reference.

---

## 2) Current-state constraints in this repo
Current implementation is LCY/FCY-centric:
- `CurrencyController` holds `lcyCode`, `fcyCode`, and single manual `rate`.
- Transaction entry uses boolean `amountEntryIsFcy`.
- `Transaction.amount` is canonical LCY minor units.
- Reporting and many UI surfaces assume dual LCY/FCY conversions from one rate.
- Settings/backup persist `currency_lcy`, `currency_fcy`, `currency_rate`.

This means the redesign must touch:
- `lib/controllers/currency_controller.dart`
- `lib/controllers/transaction_controller.dart`
- `lib/widgets/inputs.dart`
- `lib/screens/new_income_form.dart`
- `lib/models/transaction.dart`
- `lib/database/db.dart`, `lib/database/operations.dart`
- `lib/utils.dart`, report/budget/summary widgets
- `lib/backup/backup_service.dart`

---

## 3) Architecture decisions

## 3.1 Terminology
- **Display currency**: single app-level currency used for balances/reports (replaces LCY naming in UX).
- **Entry currency**: currency user selected while creating/editing a transaction.
- **Base currency**: always `USD` for rate lookup and snapshot normalization.

## 3.2 Canonical storage for balances (selected model)
Use **USD canonical ledger** as the only source of truth for balances:
- `transactions.amount_usd_minor` is canonical and immutable after save.
- Display-currency values are derived at read-time from USD using resolved USD→display rates.
- Keep full per-transaction rate snapshot metadata for auditability.

Why this design:
- Default display currency can change at any time without rewriting historical rows.
- No mixed-currency ledger sums.
- USD-base requirement is native to storage and reporting.

---

## 4) Frankfurter integration design
Rates are fetched from Frankfurter using USD as source.

## 4.1 Endpoints to use (Frankfurter v2)
- Currency list: `/v2/currencies`
- Latest rates from USD: `/v2/latest?from=USD&to=...`
- Historical day rates from USD: `/v2/{YYYY-MM-DD}?from=USD&to=...`

Examples:
- `https://api.frankfurter.app/v2/latest?from=USD&to=NGN,EUR`
- `https://api.frankfurter.app/v2/2026-09-20?from=USD&to=NGN,EUR`

## 4.2 Fetch strategy
For a transaction with `entryCurrency = E`, `displayCurrency = D`, and entry date `T`:
1. Determine `asOfDay` from `T` (local date used by app).
2. Needed rates from USD:
   - `usd_to_entry` (unless `E == USD`)
   - `usd_to_display` (unless `D == USD`)
3. Request both in one call when possible (`to=E,D`) to keep snapshot coherent.

## 4.3 Fallback chain (save-time critical)
For each required quote:
1. Read cached exact-day quote (`as_of_day == requested`).
2. Network fetch for requested day.
3. If day unavailable (weekend/holiday), accept API-returned nearest valid market day and store actual `as_of_day`.
4. If still unavailable and this is **edit without amount/currency change**, allow save using existing transaction snapshot.
5. Otherwise block save with explicit error.

---

## 5) Data model changes

## 5.1 `transactions` table
Keep existing columns for backward compatibility, add:
- `entry_currency_code TEXT NOT NULL DEFAULT ''`
- `entry_amount_minor INTEGER NOT NULL DEFAULT 0` (if not already canonicalized in current branch)
- `amount_usd_minor INTEGER NOT NULL DEFAULT 0`
- `rate_usd_to_entry REAL` (nullable if entry is USD)
- `rate_usd_to_display REAL` (optional snapshot at save-time; nullable if display is USD)
- `rate_as_of_day INTEGER NOT NULL DEFAULT 0` (YYYYMMDD)
- `rate_source TEXT NOT NULL DEFAULT ''`
- `rate_inferred INTEGER NOT NULL DEFAULT 0`

`amount` remains for backward compatibility only (legacy NGN-canonical rows). New logic must treat `amount_usd_minor` as canonical.

## 5.2 FX cache table
Add/normalize a daily cache table (can reuse previous concept):
- `quote_code TEXT NOT NULL`
- `rate_usd_to_quote REAL NOT NULL`
- `as_of_day INTEGER NOT NULL`
- `fetched_at_ms INTEGER NOT NULL`
- `source TEXT NOT NULL DEFAULT 'frankfurter'`
- `UNIQUE(quote_code, as_of_day)`

(If keeping a generic `base_code/quote_code` table, enforce `base_code='USD'` in writes.)

## 5.3 Usage stats for quick selector
No new table required initially; derive top 2 with query:
- `GROUP BY entry_currency_code`
- order by `COUNT(*) DESC, MAX(date) DESC`
- `LIMIT 2`

Cache result in memory for UI responsiveness.

---

## 6) Conversion and balance math

Given user-entered `entry_amount_minor` in currency `E`:

1. Convert to USD minor (canonical persisted value):
- if `E == USD`: `amount_usd_minor = entry_amount_minor`
- else: `entry_to_usd = 1 / usd_to_entry`
  - `amount_usd_minor = round(entry_amount_minor * entry_to_usd)`

2. Persist snapshot fields with same `rate_as_of_day`.

3. At read-time for totals/UI in display currency `D`:
- if `D == USD`: display amount = `amount_usd_minor`
- else: display amount = `round(amount_usd_minor * usd_to_display_for_render)`

### Rounding policy
- Use deterministic half-up integer rounding at each persisted stage.
- Never recompute old rows from current rates for balances.

### Implication for changing display currency later
- No transaction recomputation is required.
- Re-render balances/reports from `amount_usd_minor` into the newly selected display currency.

---

## 7) UI/UX redesign

## 7.1 Transaction currency selector
Replace LCY/FCY segmented control with 3 chips:
- Chip A: top-used currency #1
- Chip B: top-used currency #2
- Chip C: `Other`

Behavior:
- If selected currency is not in top 2, chip C label shows selected code.
- Initial fallback when no history: `[displayCurrency, USD, Other]`.

## 7.2 Entry flow
- On currency select, attempt fetch/resolve rates immediately.
- On Save, enforce save-time `ensureRates()` to guarantee transaction can be created/updated.

## 7.3 Settings
Replace old settings block fields:
- remove FCY selection and manual pair-rate input.
- keep display currency selector.
- add “last FX sync time/status” and optional “sync now”.
- keep debug/read-only FX table view.

---

## 8) Reports and totals
- Canonical ledger sum is `SUM(transactions.amount_usd_minor)`.
- Default report display currency is current app display currency (formerly LCY), rendered from USD canonical totals.
- USD should be available as base/reference display at all times.
- Historical transaction-level displays stay locked via each row snapshot; aggregate rendering uses current display-currency selection from USD base.

---

## 9) Migration and backward compatibility

## 9.1 Settings migration
- Migrate `currency_lcy` → `display_currency_code`.
- Keep reading old keys for one release fallback.
- Deprecate but do not immediately delete `currency_fcy` and `currency_rate` keys.

## 9.2 Transaction migration from old LCY/FCY model
Legacy rows only carry `entryCurrency in {lcy,fcy}` and possibly `entryAmount`.

Backfill rules (selected):
- `entry_currency_code`:
  - `lcy` → old `currency_lcy`
  - `fcy` → old `currency_fcy` (inferred)
- `entry_amount_minor` from old entry amount (or amount if absent)
- `amount_usd_minor` for **all legacy rows** is derived using migration-time app `currency_rate` value as default conversion basis and locked thereafter.
  - legacy NGN-canonical rows are treated as locked-to-NGN with inferred USD base from migration rate.
  - set `rate_inferred=1` for migrated legacy rows.
- `rate_source='legacy_inferred_settings_rate'` for inferred rows

Important: migration is inferred because exact historical day rates are unavailable for old rows; balances remain stable after migration because canonical USD is persisted once.

## 9.3 Backup format
Extend backup payload:
- transaction snapshot fields above
- FX cache rows
- new display-currency settings key
Import must support both old and new backup formats.

---

## 10) Edge cases to explicitly handle
1. **Weekend/holiday entry date**: accept nearest available quote day from API; persist actual day used.
2. **Unsupported currency code**: reject selection with clear message.
3. **Offline entry**:
   - allow only if cache has required rates for the requested day (or acceptable fallback policy)
   - otherwise block save.
4. **Edit existing transaction**:
   - if amount/currency unchanged, preserve old snapshot even if network down.
   - if changed, require fresh resolvable rate set.
5. **Display currency equals entry currency**: conversions simplify; still store USD snapshot for consistency.
6. **Large numbers / rounding drift**: use integer minor units everywhere persisted.
7. **Balance integrity under rate changes**: no historical recalculation of canonical `amount_usd_minor`.

---

## 11) Implementation plan (fresh, phased)

## Phase 1 — Foundation
- Introduce new constants and schema migration.
- Add FX cache repository and Frankfurter client service.
- Add daily sync job and on-demand fetch utility.

## Phase 2 — Transaction domain
- Extend `Transaction` model and DB operations.
- Replace boolean FCY logic with code-based `entry_currency_code`.
- Implement save-time rate guarantee and locked snapshot persistence.

## Phase 3 — UI rework
- Replace selector with top2+other component.
- Update settings currency block to display-currency-only model.
- Keep/readjust transaction detail presentation for entry vs display amounts.

## Phase 4 — Reporting + backup
- Ensure report SQL and exports use canonical display totals plus USD base totals.
- Extend backup import/export and compatibility tests.

## Phase 5 — Cleanup
- Remove obsolete FCY-only APIs, toggles, and dual-total assumptions where no longer needed.
- Keep compatibility shims for one release window.

---

## 12) Test plan

### Unit tests
- FX parse/cache/upsert/day fallback.
- Conversion math and rounding for all combinations (`E==USD`, `D==USD`, neither).
- Selector top-2 derivation query.

### Integration tests
- Create/update transaction with:
  - cached rate only
  - fetch required
  - no rate available (blocked save)
- Migration from LCY/FCY legacy rows.
- Backup roundtrip for new schema.

### Regression tests
- Balance/report totals remain stable after remote rates change.
- Old backups import successfully.
- Existing non-currency modules unaffected.

---

## 13) Recommended acceptance criteria
1. No LCY/FCY toggle exists in transaction entry.
2. Transaction entry always uses code-based currency selection (top2+other).
3. Non-USD entry save works by fetching USD-base rates from Frankfurter v2 when needed.
4. Canonical ledger is USD (`amount_usd_minor`) and never recomputed on display-currency change.
5. Changing default display currency requires no data rewrite; balances re-render from USD base.
6. Reports default to display currency totals with USD base/reference available.
7. Legacy data migrates as inferred NGN-locked rows with USD canonical persisted using migration-time rate.

---

## 14) Notes inspired by prior iteration
The previous approach correctly introduced:
- per-transaction locked FX snapshot concept,
- FX cache table,
- fallback and save-time guardrails,
- backup compatibility extensions.

This redesign keeps those strengths, but shifts the rate model from LCY/FCY pair math to a strict USD-base graph and a top2+other currency-entry UX.
