-- ============================================================
-- VIEW: vw_provider_anomaly
-- PURPOSE: Detects suspicious providers — mills, blacklisted,
--          high volume low rejection, concentrated claimants.
--          One row per provider. 2,000 providers total.
-- FLAGS: Blacklisted, Provider Mill, High Volume Low Rejection,
--        Concentrated Claimants, Normal
-- DEPENDS ON: silver_providers, silver_claims
-- NOTE: Uses nested subquery structure to avoid row multiplication
--       that occurs when joining silver_claims twice.
--       max_claims_single_day uses correlated subquery
--       to calculate peak daily volume per provider safely.
--       rejection_rate_numeric pre-converted in inner query
--       so outer CASE block reads an already-numeric value.
--       Threshold > 200 claims used instead of blueprint's 500
--       because max claims any provider has in this dataset is 316.
-- ============================================================

CREATE OR REPLACE VIEW claimsight_db.vw_provider_anomaly AS
SELECT
    provider_id,
    provider_name,
    provider_type,
    city,
    state,
    is_blacklisted,
    is_mill_provider,
    rejection_rate,
    rejection_rate_numeric,
    total_claims_submitted,
    claims_in_dataset,
    total_claimed_amount,
    avg_claimed_amount,
    unique_policyholders,
    unique_claim_dates,
    avg_daily_claims,
    max_claims_single_day,

    -- Anomaly flag — first match wins, most severe checked first
    CASE
        -- Blacklisted: officially banned provider, highest priority
        WHEN LOWER(CAST(is_blacklisted AS VARCHAR)) = 'true'
             THEN 'Blacklisted'

        -- Provider Mill: pre-designated high volume low rejection provider
        WHEN LOWER(CAST(is_mill_provider AS VARCHAR)) = 'true'
             THEN 'Provider Mill'

        -- High Volume Low Rejection: behaves like a mill but not officially labelled
        -- Explicitly excludes mills and blacklisted to avoid overlap
        -- Note: returns 0 providers in this dataset because all high-volume
        -- low-rejection providers are pre-labelled as mills by the generator
        WHEN claims_in_dataset > 200
             AND rejection_rate_numeric < 0.10
             AND LOWER(CAST(is_mill_provider AS VARCHAR)) != 'true'
             AND LOWER(CAST(is_blacklisted AS VARCHAR)) != 'true'
             THEN 'High Volume Low Rejection'

        -- Concentrated Claimants: fewer than 5 unique policyholders
        -- filing more than 20 claims — fraud ring signal
        WHEN unique_policyholders < 5
             AND claims_in_dataset > 20
             THEN 'Concentrated Claimants'

        ELSE 'Normal'
    END AS anomaly_flag

FROM (
    -- Inner query: aggregates all claim activity per provider
    -- Runs first, outer query reads completed results
    SELECT
        p.provider_id,
        p.provider_name,
        p.provider_type,
        p.city,
        p.state,
        p.is_blacklisted,
        p.is_mill_provider,
        p.rejection_rate,
        -- Pre-convert rejection_rate to DOUBLE here so outer CASE
        -- block can compare numerically without re-casting
        TRY_CAST(p.rejection_rate AS DOUBLE) AS rejection_rate_numeric,
        p.total_claims_submitted,

        -- Count claims in 2024 dataset for this provider
        COUNT(c.claim_id) AS claims_in_dataset,

        -- Total and average financial exposure per provider
        SUM(TRY_CAST(c.claimed_amount AS DOUBLE)) AS total_claimed_amount,
        AVG(TRY_CAST(c.claimed_amount AS DOUBLE)) AS avg_claimed_amount,

        -- Unique policyholders — used for Concentrated Claimants flag
        -- DISTINCT required because one policyholder can have many claims
        COUNT(DISTINCT c.policyholder_id) AS unique_policyholders,

        -- Unique claim dates — how spread out is the activity
        COUNT(DISTINCT c.claim_date) AS unique_claim_dates,

        -- Average claims per active day
        -- NULLIF prevents division by zero for providers with no claim dates
        -- CAST to DOUBLE forces decimal division not integer division
        CAST(COUNT(c.claim_id) AS DOUBLE) /
        NULLIF(COUNT(DISTINCT c.claim_date), 0) AS avg_daily_claims,

        -- Peak single day volume — correlated subquery runs per provider
        -- Avoids row multiplication from joining silver_claims twice
        (
            SELECT MAX(daily_volume)
            FROM (
                SELECT COUNT(*) AS daily_volume
                FROM silver_claims sc
                WHERE sc.provider_id = p.provider_id
                GROUP BY sc.claim_date
            )
        ) AS max_claims_single_day

    FROM silver_providers p
    -- LEFT JOIN keeps all 2000 providers even those with zero 2024 claims
    LEFT JOIN silver_claims c ON p.provider_id = c.provider_id

    GROUP BY
        p.provider_id, p.provider_name, p.provider_type,
        p.city, p.state, p.is_blacklisted, p.is_mill_provider,
        p.rejection_rate, p.total_claims_submitted
);