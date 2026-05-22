-- ============================================================
-- VIEW: vw_investigation_queue
-- PURPOSE: Prioritised daily work list for fraud investigators.
--          Shows only Red and Amber band claims (11,313 total).
--          Green band excluded — low risk, no investigation needed.
--          priority_rank 1 = most urgent claim in each band.
-- DEPENDS ON: vw_claim_risk_score (View 1)
--             vw_fraud_signal_classification (View 2)
--             silver_providers, silver_policyholders
--             Must create Views 1 and 2 before this view.
-- NOTE: ROW_NUMBER OVER (PARTITION BY risk_band) assigns ranks
--       independently within each band — Red rank 1 and
--       Amber rank 1 are separate, not comparable.
--       TRY_CAST on claimed_amount in ORDER BY — without it
--       sorting is alphabetical: "90000" before "300000"
--       because "9" > "3" in string comparison.
--       AS provider_city and AS policyholder_age rename columns
--       to avoid ambiguity — both tables have city and age columns.
--       ORDER BY at bottom controls display order (Red first).
--       ORDER BY inside OVER() controls rank assignment only.
-- ============================================================

CREATE OR REPLACE VIEW claimsight_db.vw_investigation_queue AS
SELECT
    -- Claim identification and financial details
    rs.claim_id,
    rs.claim_date,
    rs.claim_type,
    rs.claimed_amount,

    -- Risk scoring from View 1
    rs.total_risk_score,
    rs.risk_band,

    -- Individual signal scores — tells investigator exactly WHY claim is suspicious
    -- Each signal worth 0-20 points, total max 100
    rs.score_inflated_amount,
    rs.score_provider_risk,
    rs.score_prior_rejections,
    rs.score_policy_age,
    rs.score_threshold_gaming,

    -- Human readable fraud type from View 2
    -- Tells investigator which fraud pattern to investigate
    fs.fraud_signal,

    -- Provider context — who processed this claim
    p.provider_name,
    p.city AS provider_city,      -- renamed to avoid conflict with ph.city
    p.is_mill_provider,
    p.is_blacklisted,

    -- Policyholder context — who filed this claim
    ph.policyholder_name,
    ph.age AS policyholder_age,   -- renamed to avoid conflict with p.age
    ph.risk_profile,
    ph.previous_rejections_count,

    -- Priority rank within each band
    -- PARTITION BY risk_band → ranks restart from 1 for each band
    -- ORDER BY score DESC → highest score gets rank 1
    -- TRY_CAST on claimed_amount → prevents alphabetical sort of numbers
    -- Secondary sort by amount → breaks ties when scores are equal
    ROW_NUMBER() OVER (
        PARTITION BY rs.risk_band
        ORDER BY rs.total_risk_score DESC,
                 TRY_CAST(rs.claimed_amount AS DOUBLE) DESC
    ) AS priority_rank

FROM vw_claim_risk_score rs
-- LEFT JOIN View 2 — never drop a claim if fraud_signal is missing
LEFT JOIN vw_fraud_signal_classification fs
    ON rs.claim_id = fs.claim_id
-- LEFT JOIN reference tables — never drop a claim if provider/policyholder missing
LEFT JOIN silver_providers p
    ON rs.provider_id = p.provider_id
LEFT JOIN silver_policyholders ph
    ON rs.policyholder_id = ph.policyholder_id

-- Only Red and Amber — Green band is low risk, no investigation needed
WHERE rs.risk_band IN ('Red', 'Amber')

-- Display order: Red band first (most severe), then Amber
-- CASE assigns Red=1, Amber=2 to override alphabetical sort
-- Within each band, highest risk score appears first
ORDER BY
    CASE rs.risk_band WHEN 'Red' THEN 1 ELSE 2 END,
    rs.total_risk_score DESC;