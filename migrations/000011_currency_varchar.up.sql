-- 000011: replace bpchar CHAR(3) currency columns with varchar(3).
--
-- Why
-- ---
-- CHAR(n) is blank-padded ('EU' is stored as 'EU '), so Postgres reports these
-- columns as `character`/bpchar and Hasura exposes a separate `bpchar` scalar.
-- A plain GraphQL String value cannot be coerced into `bpchar`, so clients
-- cannot write these columns directly; bpchar also has its own comparison
-- semantics (trailing blanks are insignificant) that differ from text/varchar.
-- varchar(3) stores the same ISO codes without padding and is exposed by Hasura
-- as `String`.
--
-- Data
-- ----
-- The bpchar -> varchar cast strips trailing blanks (documented Postgres
-- behaviour). Real currency codes are exactly 3 characters, so values are
-- unchanged; a hypothetical shorter code would simply become unpadded. The down
-- migration restores CHAR(3) and re-pads such values.
--
-- Dependencies handled below
-- --------------------------
--   * views tx.v_transactions_full and account.v_active_accounts read these
--     columns, so they must be dropped before ALTER TYPE and recreated after;
--   * every currency column is FK-referenced to fx.currencies(code), so those
--     constraints are dropped and re-added (NOT VALID + VALIDATE keeps locks
--     short, matching the 0002 pattern).
--
-- Note: 10 columns exist in db_schema.sql; budget.budget_plans.currency is the
-- 11th, added later by 000010.
--
-- After applying: reload Hasura metadata (hasura metadata reload, or Console ->
-- Settings -> Reload metadata) so its schema cache re-introspects these columns
-- as `String` instead of `bpchar`. No metadata YAML change is needed: Hasura
-- stores permission column lists, not column scalar types.

BEGIN;

-- Fail fast instead of queueing behind a long-running query; the transaction
-- rolls back cleanly if a table lock cannot be acquired.
SET LOCAL lock_timeout = '10s';

-- 1. Drop dependent views (recreated verbatim at the end). ------------------

DROP VIEW IF EXISTS tx.v_transactions_full;
DROP VIEW IF EXISTS account.v_active_accounts;

-- 2. Drop all FKs that reference fx.currencies(code). -----------------------

ALTER TABLE identity.organizations
    DROP CONSTRAINT IF EXISTS fk_org_base_currency;

ALTER TABLE account.accounts
    DROP CONSTRAINT IF EXISTS fk_account_currency;

ALTER TABLE tx.transactions
    DROP CONSTRAINT IF EXISTS fk_tx_currency;

ALTER TABLE budget.budget_limits
    DROP CONSTRAINT IF EXISTS fk_limit_currency;

ALTER TABLE invest.assets
    DROP CONSTRAINT IF EXISTS fk_asset_currency;

ALTER TABLE analytics.daily_category_summary
    DROP CONSTRAINT IF EXISTS fk_dcs_currency;

ALTER TABLE analytics.net_worth_snapshots
    DROP CONSTRAINT IF EXISTS fk_nws_currency;

-- fx.rates created its FKs inline in 0001; these are the auto-generated names.
ALTER TABLE fx.rates
    DROP CONSTRAINT IF EXISTS rates_base_code_fkey;
ALTER TABLE fx.rates
    DROP CONSTRAINT IF EXISTS rates_quote_code_fkey;

-- 3. Convert the parent key first, then every referencing column. ----------

ALTER TABLE fx.currencies
    ALTER COLUMN code TYPE varchar(3) USING code::varchar(3);

ALTER TABLE identity.organizations
    ALTER COLUMN base_currency TYPE varchar(3) USING base_currency::varchar(3);

ALTER TABLE fx.rates
    ALTER COLUMN base_code TYPE varchar(3) USING base_code::varchar(3);
ALTER TABLE fx.rates
    ALTER COLUMN quote_code TYPE varchar(3) USING quote_code::varchar(3);

ALTER TABLE account.accounts
    ALTER COLUMN currency TYPE varchar(3) USING currency::varchar(3);

ALTER TABLE tx.transactions
    ALTER COLUMN currency TYPE varchar(3) USING currency::varchar(3);

ALTER TABLE budget.budget_limits
    ALTER COLUMN currency TYPE varchar(3) USING currency::varchar(3);

-- Added by 000010; it has no FK, but the column must match the rest.
ALTER TABLE budget.budget_plans
    ALTER COLUMN currency TYPE varchar(3) USING currency::varchar(3);

ALTER TABLE invest.assets
    ALTER COLUMN currency TYPE varchar(3) USING currency::varchar(3);

-- currency is part of this table's PK; ALTER TYPE rebuilds the PK index.
ALTER TABLE analytics.daily_category_summary
    ALTER COLUMN currency TYPE varchar(3) USING currency::varchar(3);

ALTER TABLE analytics.net_worth_snapshots
    ALTER COLUMN currency TYPE varchar(3) USING currency::varchar(3);

-- 4. Recreate the currency FKs. NOT VALID + VALIDATE keeps the
--    ACCESS EXCLUSIVE window brief on populated tables. ---------------------

ALTER TABLE identity.organizations
    ADD CONSTRAINT fk_org_base_currency
    FOREIGN KEY (base_currency) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE account.accounts
    ADD CONSTRAINT fk_account_currency
    FOREIGN KEY (currency) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE tx.transactions
    ADD CONSTRAINT fk_tx_currency
    FOREIGN KEY (currency) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE budget.budget_limits
    ADD CONSTRAINT fk_limit_currency
    FOREIGN KEY (currency) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE invest.assets
    ADD CONSTRAINT fk_asset_currency
    FOREIGN KEY (currency) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE analytics.daily_category_summary
    ADD CONSTRAINT fk_dcs_currency
    FOREIGN KEY (currency) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE analytics.net_worth_snapshots
    ADD CONSTRAINT fk_nws_currency
    FOREIGN KEY (currency) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE fx.rates
    ADD CONSTRAINT rates_base_code_fkey
    FOREIGN KEY (base_code) REFERENCES fx.currencies(code) NOT VALID;
ALTER TABLE fx.rates
    ADD CONSTRAINT rates_quote_code_fkey
    FOREIGN KEY (quote_code) REFERENCES fx.currencies(code) NOT VALID;

ALTER TABLE identity.organizations
    VALIDATE CONSTRAINT fk_org_base_currency;
ALTER TABLE account.accounts
    VALIDATE CONSTRAINT fk_account_currency;
ALTER TABLE tx.transactions
    VALIDATE CONSTRAINT fk_tx_currency;
ALTER TABLE budget.budget_limits
    VALIDATE CONSTRAINT fk_limit_currency;
ALTER TABLE invest.assets
    VALIDATE CONSTRAINT fk_asset_currency;
ALTER TABLE analytics.daily_category_summary
    VALIDATE CONSTRAINT fk_dcs_currency;
ALTER TABLE analytics.net_worth_snapshots
    VALIDATE CONSTRAINT fk_nws_currency;
ALTER TABLE fx.rates
    VALIDATE CONSTRAINT rates_base_code_fkey;
ALTER TABLE fx.rates
    VALIDATE CONSTRAINT rates_quote_code_fkey;

-- 5. Recreate the views with their current definitions. --------------------

CREATE VIEW account.v_active_accounts AS
SELECT id, org_id, owner_user_id, name, type, currency, balance_minor,
       initial_amount, is_hidden
FROM account.accounts
WHERE deleted_at IS NULL AND is_archived = false;

CREATE VIEW tx.v_transactions_full AS
SELECT
    t.id,
    t.org_id,
    t.kind,
    t.amount_minor,
    t.currency,
    t.amount_in_account_currency_minor,
    t.occurred_at,
    t.description,
    t.source,
    t.created_at,
    a.id       AS account_id,
    a.name     AS account_name,
    a.currency AS account_currency,
    c.id       AS category_id,
    c.name     AS category_name,
    ta.id      AS to_account_id,
    ta.name    AS to_account_name
FROM tx.transactions t
LEFT JOIN account.accounts a  ON a.id  = t.account_id
LEFT JOIN tx.categories    c  ON c.id  = t.category_id
LEFT JOIN account.accounts ta ON ta.id = t.to_account_id
WHERE t.deleted_at IS NULL;

COMMIT;
