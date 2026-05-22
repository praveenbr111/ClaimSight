-- ============================================================
-- VIEW: vw_claim_risk_score
-- PURPOSE: Scores every claim 0-100 for fraud risk across
--          5 signals. Assigns Red/Amber/Green risk band.
--          Red = 61-100 (investigate immediately)
--          Amber = 31-60 (review needed)
--          Green = 0-30 (approve fast)
-- DEPENDS ON: silver_claims, silver_procedures,
--             silver_providers, silver_policyholders,
--             silver_policies
-- NOTE: All numeric columns TRY_CAST from varchar
--       because Glue stored them as strings from CSV
-- ============================================================

CREATE OR REPLACE VIEW claimsight_db.vw_claim_risk_score AS
WITH procedure_benchmarks AS (
    SELECT
        procedure_code,
        typical_median_amount,
        typical_max_amount
    FROM silver_procedures
),
provider_stats AS (
    SELECT
        provider_id,
        rejection_rate,
        is_blacklisted,
        is_mill_provider
    FROM silver_providers
),
policyholder_stats AS (
    SELECT
        policyholder_id,
        previous_rejections_count,
        previous_claims_count,
        risk_profile
    FROM silver_policyholders
),
policy_info AS (
    SELECT
        policy_id,
        policy_start_date
    FROM silver_policies
)
SELECT
    c.claim_id,
    c.policy_id,
    c.policyholder_id,
    c.provider_id,
    c.claim_date,
    c.claim_type,
    TRY_CAST(c.claimed_amount AS DOUBLE) AS claimed_amount,
    c.claim_status,

    -- SIGNAL 1: Amount vs procedure benchmark (0-20 points)
    -- If claim is 5x the normal cost for that procedure = max 20 points
    CASE
        WHEN TRY_CAST(pb.typical_median_amount AS DOUBLE) IS NULL THEN 0
        WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 5 THEN 20
        WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 3 THEN 15
        WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 2 THEN 10
        WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 1.5 THEN 5
        ELSE 0
    END AS score_inflated_amount,

    -- SIGNAL 2: Provider risk (0-20 points)
    -- Blacklisted providers = 20, mill providers = 15
    -- High rejection rate providers = 5-10
    CASE
        WHEN LOWER(CAST(ps.is_blacklisted AS VARCHAR)) = 'true' THEN 20
        WHEN LOWER(CAST(ps.is_mill_provider AS VARCHAR)) = 'true' THEN 15
        WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.35 THEN 10
        WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.25 THEN 5
        ELSE 0
    END AS score_provider_risk,

    -- SIGNAL 3: Policyholder prior rejections (0-20 points)
    -- 3+ prior rejections = max 20 points
    CASE
        WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) >= 3 THEN 20
        WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 2 THEN 15
        WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 1 THEN 8
        ELSE 0
    END AS score_prior_rejections,

    -- SIGNAL 4: Policy age at claim date (0-20 points)
    -- Claim within 7 days of policy start = max 20 points
    -- Signals pre-planned fraud or instant claim fraud
    CASE
        WHEN date_diff('day',
             date_parse(pi.policy_start_date, '%Y-%m-%d'),
             date_parse(c.claim_date, '%Y-%m-%d')) <= 7 THEN 20
        WHEN date_diff('day',
             date_parse(pi.policy_start_date, '%Y-%m-%d'),
             date_parse(c.claim_date, '%Y-%m-%d')) <= 30 THEN 15
        WHEN date_diff('day',
             date_parse(pi.policy_start_date, '%Y-%m-%d'),
             date_parse(c.claim_date, '%Y-%m-%d')) <= 90 THEN 5
        ELSE 0
    END AS score_policy_age,

    -- SIGNAL 5: Threshold gaming detection (0-20 points)
    -- Amount between Rs 47,000-49,999 = deliberate stay below
    -- Rs 50,000 manual review trigger
    CASE
        WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 47000 AND 49999 THEN 20
        WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 45000 AND 49999 THEN 10
        ELSE 0
    END AS score_threshold_gaming,

    -- TOTAL RISK SCORE (0-100) — sum of all 5 signals
    (
        CASE
            WHEN TRY_CAST(pb.typical_median_amount AS DOUBLE) IS NULL THEN 0
            WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 5 THEN 20
            WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 3 THEN 15
            WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 2 THEN 10
            WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 1.5 THEN 5
            ELSE 0
        END +
        CASE
            WHEN LOWER(CAST(ps.is_blacklisted AS VARCHAR)) = 'true' THEN 20
            WHEN LOWER(CAST(ps.is_mill_provider AS VARCHAR)) = 'true' THEN 15
            WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.35 THEN 10
            WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.25 THEN 5
            ELSE 0
        END +
        CASE
            WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) >= 3 THEN 20
            WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 2 THEN 15
            WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 1 THEN 8
            ELSE 0
        END +
        CASE
            WHEN date_diff('day',
                 date_parse(pi.policy_start_date, '%Y-%m-%d'),
                 date_parse(c.claim_date, '%Y-%m-%d')) <= 7 THEN 20
            WHEN date_diff('day',
                 date_parse(pi.policy_start_date, '%Y-%m-%d'),
                 date_parse(c.claim_date, '%Y-%m-%d')) <= 30 THEN 15
            WHEN date_diff('day',
                 date_parse(pi.policy_start_date, '%Y-%m-%d'),
                 date_parse(c.claim_date, '%Y-%m-%d')) <= 90 THEN 5
            ELSE 0
        END +
        CASE
            WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 47000 AND 49999 THEN 20
            WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 45000 AND 49999 THEN 10
            ELSE 0
        END
    ) AS total_risk_score,

    -- RISK BAND — Green / Amber / Red
    -- Red >= 61, Amber >= 31, Green < 31
    CASE
        WHEN (
            CASE WHEN TRY_CAST(pb.typical_median_amount AS DOUBLE) IS NULL THEN 0
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 5 THEN 20
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 3 THEN 15
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 2 THEN 10
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 1.5 THEN 5
                 ELSE 0 END +
            CASE WHEN LOWER(CAST(ps.is_blacklisted AS VARCHAR)) = 'true' THEN 20
                 WHEN LOWER(CAST(ps.is_mill_provider AS VARCHAR)) = 'true' THEN 15
                 WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.35 THEN 10
                 WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.25 THEN 5
                 ELSE 0 END +
            CASE WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) >= 3 THEN 20
                 WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 2 THEN 15
                 WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 1 THEN 8
                 ELSE 0 END +
            CASE WHEN date_diff('day',
                      date_parse(pi.policy_start_date, '%Y-%m-%d'),
                      date_parse(c.claim_date, '%Y-%m-%d')) <= 7 THEN 20
                 WHEN date_diff('day',
                      date_parse(pi.policy_start_date, '%Y-%m-%d'),
                      date_parse(c.claim_date, '%Y-%m-%d')) <= 30 THEN 15
                 WHEN date_diff('day',
                      date_parse(pi.policy_start_date, '%Y-%m-%d'),
                      date_parse(c.claim_date, '%Y-%m-%d')) <= 90 THEN 5
                 ELSE 0 END +
            CASE WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 47000 AND 49999 THEN 20
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 45000 AND 49999 THEN 10
                 ELSE 0 END
        ) >= 61 THEN 'Red'
        WHEN (
            CASE WHEN TRY_CAST(pb.typical_median_amount AS DOUBLE) IS NULL THEN 0
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 5 THEN 20
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 3 THEN 15
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 2 THEN 10
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) > TRY_CAST(pb.typical_median_amount AS DOUBLE) * 1.5 THEN 5
                 ELSE 0 END +
            CASE WHEN LOWER(CAST(ps.is_blacklisted AS VARCHAR)) = 'true' THEN 20
                 WHEN LOWER(CAST(ps.is_mill_provider AS VARCHAR)) = 'true' THEN 15
                 WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.35 THEN 10
                 WHEN TRY_CAST(ps.rejection_rate AS DOUBLE) > 0.25 THEN 5
                 ELSE 0 END +
            CASE WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) >= 3 THEN 20
                 WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 2 THEN 15
                 WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 1 THEN 8
                 ELSE 0 END +
            CASE WHEN date_diff('day',
                      date_parse(pi.policy_start_date, '%Y-%m-%d'),
                      date_parse(c.claim_date, '%Y-%m-%d')) <= 7 THEN 20
                 WHEN date_diff('day',
                      date_parse(pi.policy_start_date, '%Y-%m-%d'),
                      date_parse(c.claim_date, '%Y-%m-%d')) <= 30 THEN 15
                 WHEN date_diff('day',
                      date_parse(pi.policy_start_date, '%Y-%m-%d'),
                      date_parse(c.claim_date, '%Y-%m-%d')) <= 90 THEN 5
                 ELSE 0 END +
            CASE WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 47000 AND 49999 THEN 20
                 WHEN TRY_CAST(c.claimed_amount AS DOUBLE) BETWEEN 45000 AND 49999 THEN 10
                 ELSE 0 END
        ) >= 31 THEN 'Amber'
        ELSE 'Green'
    END AS risk_band

FROM silver_claims c
LEFT JOIN procedure_benchmarks pb ON c.procedure_code = pb.procedure_code
LEFT JOIN provider_stats ps ON c.provider_id = ps.provider_id
LEFT JOIN policyholder_stats ph ON c.policyholder_id = ph.policyholder_id
LEFT JOIN policy_info pi ON c.policy_id = pi.policy_id;