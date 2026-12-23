-- MAEL FOODS | Migration 0038
-- Trigger helper must not be directly executable by API roles.
revoke all on function finance.finalize_customer_receipt_settlement_reversal() from public,anon,authenticated;
