-- ============================================================
-- VIEW: vw_fraud_signal_classification
-- PURPOSE: Labels every claim with a specific fraud signal type.
--          Investigators see WHY a claim is suspicious,
--          not just HOW suspicious it is.
-- SIGNALS: Duplicate Claim, Inflated Billing, New Policy Claim,
--          Threshold Gaming, Diagnosis Mismatch, No Signal
-- DEPENDS ON: silver_claims, silver_procedures, silver_policies
-- NOTE: CASE order matters — first match wins.
--       Duplicate Claim checked first as highest priority.
--       Window function uses RANGE INTERVAL — requires
--       date_parse to convert varchar date to DATE type.
-- ============================================================

CREATE OR REPLACE VIEW claimsight_db.vw_fraud_signal_classification AS
WITH proc_bench AS (
    -- Pull only the columns needed for inflated billing check
    SELECT procedure_code, typical_median_amount
    FROM silver_procedures
),
pol_info AS (
    -- Pull only the columns needed for new policy claim check
    SELECT policy_id, policy_start_date
    FROM silver_policies
)
SELECT
    c.claim_id,
    c.claim_date,
    c.claim_type,
    c.claimed_amount,
    c.provider_id,
    c.policyholder_id,

    CASE
        -- SIGNAL 1: Duplicate Claim
        -- Same policyholder + same amount within 30 days of each other
        -- Window function counts matching claims in a 60-day sliding window
        -- RANGE INTERVAL requires date_parse to convert varchar to DATE
        WHEN COUNT(*) OVER (
            PARTITION BY c.policyholder_id,
                         TRY_CAST(c.claimed_amount AS DOUBLE)
            ORDER BY date_parse(c.claim_date, '%Y-%m-%d')
            RANGE BETWEEN INTERVAL '30' DAY PRECEDING
                      AND INTERVAL '30' DAY FOLLOWING
        ) > 1 THEN 'Duplicate Claim'

        -- SIGNAL 2: Inflated Billing
        -- Claimed amount more than 3x the typical median for this procedure
        -- IS NOT NULL check required because LEFT JOIN may return NULL
        -- for procedure codes not found in silver_procedures
        WHEN pb.typical_median_amount IS NOT NULL
             AND TRY_CAST(c.claimed_amount AS DOUBLE)
                 > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 3
             THEN 'Inflated Billing'

        -- SIGNAL 3: New Policy Claim
        -- Claim filed within 30 days of policy start date
        -- Signals pre-existing condition fraud or pre-planned fraud
        WHEN date_diff('day',
             date_parse(pi.policy_start_date, '%Y-%m-%d'),
             date_parse(c.claim_date, '%Y-%m-%d')) <= 30
             THEN 'New Policy Claim'

        -- SIGNAL 4: Threshold Gaming
        -- Amount deliberately kept just below Rs 50,000 manual review trigger
        -- Fraudsters know claims above Rs 50,000 get human review
        WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 47000 AND 49999
             THEN 'Threshold Gaming'

        -- SIGNAL 5: Diagnosis Mismatch
        -- Health claim filed using a Motor procedure code
        -- Physically impossible — signals deliberate wrong code for higher payout
        WHEN c.claim_type = 'Health'
             AND c.procedure_code LIKE 'MTR%'
             THEN 'Diagnosis Mismatch'

        ELSE 'No Signal'
    END AS fraud_signal

FROM silver_claims c
-- LEFT JOIN keeps all claims even if procedure or policy not found
LEFT JOIN proc_bench pb ON c.procedure_code = pb.procedure_code
LEFT JOIN pol_info pi ON c.policy_id = pi.policy_id;