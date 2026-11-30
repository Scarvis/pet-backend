-- 000011 (down): restore CHAR(3) for the currency columns.
--
-- Reverses 000011. The varchar -> bpchar cast pads values with spaces, which is
-- the original storage format for all currency codes.
--
-- Caveat: if any rows were written while the columns were varchar(3) with
-- values that differ only by trailing blanks (e.g. 'US' and 'US '), the cast
-- can collapse them into the same bpchar value and violate a PK/unique index
-- (analytics.daily_category_summary, fx.currencies, fx.rates). Clean those rows
-- before rolling back.

BEGIN;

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

ALTER TABLE fx.rates
    DROP CONSTRAINT IF EXISTS rates_base_code_fkey;
ALTER TABLE fx.rates
    DROP CONSTRAINT IF EXISTS rates_quote_code_fkey;

-- 3. Convert back to CHAR(3). ---------------------------------------------

ALTER TABLE fx.currencies
    ALTER COLUMN code TYPE char(3) USING code::char(3);

ALTER TABLE identity.organizations
    ALTER COLUMN base_currency TYPE char(3) USING base_currency::char(3);

ALTER TABLE fx.rates
    ALTER COLUMN base_code TYPE char(3) USING base_code::char(3);
ALTER TABLE fx.rates
    ALTER COLUMN quote_code TYPE char(3) USING quote_code::char(3);

ALTER TABLE account.accounts
    ALTER COLUMN currency TYPE char(3) USING currency::char(3);

ALTER TABLE tx.transactions
    ALTER COLUMN currency TYPE char(3) USING currency::char(3);

ALTER TABLE budget.budget_limits
    ALTER COLUMN currency TYPE char(3) USING currency::char(3);

ALTER TABLE budget.budget_plans
    ALTER COLUMN currency TYPE char(3) USING currency::char(3);

ALTER TABLE invest.assets
    ALTER COLUMN currency TYPE char(3) USING currency::char(3);

ALTER TABLE analytics.daily_category_summary
    ALTER COLUMN currency TYPE char(3) USING currency::char(3);

ALTER TABLE analytics.net_worth_snapshots
    ALTER COLUMN currency TYPE char(3) USING currency::char(3);

-- 4. Recreate the currency FKs. -------------------------------------------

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

-- 5. Recreate the views. ---------------------------------------------------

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
