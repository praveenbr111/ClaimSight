-- ============================================================
-- VIEW: vw_policyholder_risk_profile
-- PURPOSE: Assigns every policyholder a risk tier based on
--          KYC status, prior rejections, claim frequency,
--          and provider diversity. One row per policyholder.
--          50,000 policyholders total.
-- TIERS: Critical, High, Medium, Low
-- DEPENDS ON: silver_policyholders, silver_claims
-- NOTE: CASE order matters — Critical checked first.
--       TRY_CAST on previous_rejections_count because Glue
--       stored integer column as varchar from CSV.
--       COUNT(c.claim_id) used directly in CASE WHEN — valid
--       here because it runs within the same GROUP BY operation
--       unlike View 3 which needed a nested subquery.
-- ============================================================

CREATE OR REPLACE VIEW claimsight_db.vw_policyholder_risk_profile AS
SELECT
    ph.policyholder_id,
    ph.policyholder_name,
    ph.age,
    ph.city,
    ph.risk_profile,
    ph.previous_claims_count,
    ph.previous_rejections_count,
    ph.kyc_status,

    -- Claims filed in 2024 dataset
    -- COUNT(claim_id) not COUNT(*) — correctly returns 0 for
    -- policyholders with no 2024 claims (LEFT JOIN gives NULL)
    COUNT(c.claim_id) AS claims_in_2024,

    -- Total financial exposure for this policyholder in 2024
    SUM(TRY_CAST(c.claimed_amount AS DOUBLE)) AS total_claimed_2024,

    -- How many different providers did this policyholder use
    -- DISTINCT required — one policyholder can use same provider multiple times
    COUNT(DISTINCT c.provider_id) AS distinct_providers_used,

    -- How many different claim types did this policyholder file
    COUNT(DISTINCT c.claim_type) AS claim_types_used,

    -- Boolean flags for easy Power BI filtering
    -- KYC rejected = identity documents not verified
    CASE
        WHEN ph.kyc_status = 'Rejected' THEN TRUE
        ELSE FALSE
    END AS kyc_rejected,

    -- 3+ prior rejections = confirmed pattern of fraud attempts
    CASE
        WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) >= 3
             THEN TRUE
        ELSE FALSE
    END AS high_prior_rejections,

    -- 4+ different providers in 2024 = suspicious routing pattern
    CASE
        WHEN COUNT(DISTINCT c.provider_id) >= 4 THEN TRUE
        ELSE FALSE
    END AS multiple_providers,

    -- Risk tier assignment — first match wins, most severe first
    CASE
        -- Critical: KYC rejected OR 3+ prior rejections
        -- Either signal alone is severe enough to escalate immediately
        WHEN ph.kyc_status = 'Rejected'
             OR TRY_CAST(ph.previous_rejections_count AS INTEGER) >= 3
             THEN 'Critical'

        -- High: 2 prior rejections OR more than 5 claims in 2024
        -- Repeat pattern or unusually high claim frequency
        WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) >= 2
             OR COUNT(c.claim_id) > 5
             THEN 'High'

        -- Medium: 1 prior rejection OR pre-existing High risk label
        -- One rejection could be a mistake — watch but do not escalate yet
        WHEN TRY_CAST(ph.previous_rejections_count AS INTEGER) = 1
             OR ph.risk_profile = 'High'
             THEN 'Medium'

        -- Low: clean history, normal frequency, verified KYC
        ELSE 'Low'
    END AS policyholder_risk_tier

FROM silver_policyholders ph
-- LEFT JOIN keeps all 50,000 policyholders
-- even those who filed no claims in 2024
LEFT JOIN silver_claims c ON ph.policyholder_id = c.policyholder_id

GROUP BY
    ph.policyholder_id, ph.policyholder_name, ph.age,
    ph.city, ph.risk_profile, ph.previous_claims_count,
    ph.previous_rejections_count, ph.kyc_status;