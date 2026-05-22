-- ============================================================
-- VIEW: vw_fraud_exposure_summary
-- PURPOSE: Summarises total financial exposure by risk band.
--          The headline dashboard number for executives.
--          3 rows only — one per band: Red, Amber, Green.
-- DEPENDS ON: vw_claim_risk_score (View 1)
--             Must create View 1 before this view.
-- NOTE: Uses nested window functions SUM(SUM(...)) OVER ()
--       to calculate grand totals across all bands.
--       Inner SUM = GROUP BY aggregate per band.
--       Outer SUM OVER() = window function across all bands.
--       ORDER BY uses CASE to sort Red first (most severe)
--       instead of alphabetical which would put Amber first.
--       10000000.0 — the .0 forces decimal division to preserve
--       crore values with decimal places.
-- ============================================================

CREATE OR REPLACE VIEW claimsight_db.vw_fraud_exposure_summary AS
SELECT
    risk_band,

    -- How many claims in this band
    COUNT(claim_id) AS claim_count,

    -- Total rupees at risk in this band
    SUM(TRY_CAST(claimed_amount AS DOUBLE)) AS total_exposure_rs,

    -- Average claim amount in this band
    -- Red band average should be highest — fraudulent claims inflated
    AVG(TRY_CAST(claimed_amount AS DOUBLE)) AS avg_claim_amount,

    -- Human readable crore value for executive dashboards
    -- .0 forces decimal division — without it integer division truncates
    SUM(TRY_CAST(claimed_amount AS DOUBLE)) / 10000000.0
        AS total_exposure_crore,

    -- What percentage of ALL claims is this band
    -- CAST to DOUBLE prevents integer division
    -- SUM(COUNT()) OVER() = grand total across all bands using window function
    CAST(COUNT(claim_id) AS DOUBLE) /
        SUM(COUNT(claim_id)) OVER () * 100
        AS pct_of_total_claims,

    -- What percentage of ALL rupee exposure is this band
    -- SUM(SUM()) OVER() needed because claimed_amount has
    -- many values per band — inner SUM collapses to one per band,
    -- outer SUM OVER() totals across all bands
    SUM(TRY_CAST(claimed_amount AS DOUBLE)) /
        SUM(SUM(TRY_CAST(claimed_amount AS DOUBLE))) OVER () * 100
        AS pct_of_total_exposure

FROM vw_claim_risk_score
GROUP BY risk_band

-- Custom sort order: Red first, then Amber, then Green
-- Simple ORDER BY risk_band would give alphabetical: Amber, Green, Red
-- CASE assigns numbers: Red=1, Amber=2, Green=3
ORDER BY
    CASE risk_band
        WHEN 'Red'   THEN 1
        WHEN 'Amber' THEN 2
        WHEN 'Green' THEN 3
    END;