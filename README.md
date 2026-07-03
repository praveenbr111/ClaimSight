# ClaimSight
## Insurance Claims Fraud Detection & Risk Intelligence Pipeline — Built on AWS

> India's insurers lose an estimated **₹45,000 crore every single year to fraud** (IRDAI).
> No team of human reviewers can read millions of claims by hand.
> ClaimSight was built to answer one question: *what if every claim could be scored for fraud risk automatically, and the most suspicious ones surfaced to investigators before a single rupee is paid out?*

---

## The Story Behind ClaimSight

Insurance fraud in India isn't a small leak — it's a flood. The regulator, IRDAI, estimates the industry bleeds around **₹45,000 crore a year** to fraudulent and inflated claims. The hard part isn't that fraud is invisible; it's that there is simply too much of it to catch manually. A claims team reviewing every case by hand will always be outnumbered.

ClaimSight is my answer to that problem, built the way a modern insurer would build it — as an automated, cloud-native data pipeline that ingests every claim, cleans it, scores it for risk, and hands investigators a ranked daily worklist of the claims most likely to be fraudulent.

This repository documents that pipeline, engineered end-to-end on **Amazon Web Services**, entirely within the **AWS Free Tier** — total cloud cost: **₹0**.

---

## Chapter 1 — Manufacturing a Realistic Battlefield

Every fraud-detection system needs data to learn from, and real insurance data is (rightly) locked behind privacy walls. So the project begins by *manufacturing* a dataset that behaves like the real thing.

Using Python, I generated **154,500 insurance claims** spanning the full 2024 calendar year across four lines of business — Health, Motor, Travel, and Property — supported by 50,000 policyholders, 50,000 policies, 2,000 providers, and 500 procedure codes. This wasn't random noise. Every distribution was **calibrated against the IRDAI Annual Report 2023–24**: the claim-type mix (Motor 45%, Health 40%), the ~10% rejection rate, the 65% cashless rate for health claims, real ICD-10 diagnosis codes, tier-based hospital pricing, and log-normal claim amounts that mirror how real claims are shaped — many small, a few very large.

Then came the interesting part. Into this clean data I deliberately **wove seven distinct fraud patterns**, so the detection layer would have genuine crimes to uncover:

| # | Fraud Pattern | Share | How it hides |
|---|---------------|-------|--------------|
| 1 | Duplicate Claims | 3.0% | The same claim resubmitted twice, with the date nudged a few days |
| 2 | Inflated Billing | 4.0% | Amount pushed to 3–5.5× the procedure's typical cost |
| 3 | Provider Mills | 2.0% | One provider pushing abnormally high claim volumes |
| 4 | Threshold Gaming | 2.0% | Amounts parked *just* under the ₹50,000 manual-review line |
| 5 | New Policy Claims | 1.5% | A claim filed only days after the policy begins |
| 6 | Diagnosis Mismatch | 1.0% | A health claim carrying a motor procedure code |
| 7 | Fraud Rings | ~1.5% | Coordinated agent + provider + policyholder clusters |

Total fraud signal: **~15% of all claims (~23,000)** — squarely inside IRDAI's real-world 8–15% estimate. Hidden inside the supporting data: **23 blacklisted providers** and **15 provider mills** waiting to be caught.

---

## Chapter 2 — Laying the Foundations, Securely

Before a single file touched the cloud, the groundwork had to be right. I stood up a dedicated AWS account and — following the principle of least privilege — never touched the root account again. All work runs through a locked-down IAM user, credentials stored safely off the repository, with a **zero-spend billing alarm** watching the account like a guard dog. Security wasn't an afterthought bolted on at the end; it was step one.

---

## Chapter 3 — Building the Data Lake (Bronze & Silver)

With the account secured, the 154,500 claims moved into **Amazon S3**, organised using a **Bronze–Silver medallion architecture** — the same pattern used by serious data platforms.

- **Bronze** holds the raw CSV exactly as received, immutable and never modified. It's the original receipt you keep safe. If anything downstream goes wrong, you can always reprocess from here. The claims were partitioned by month (`claims/year=2024/month=01…12`) so future queries can scan a single month instead of the whole year.
- **Silver** is reserved for the clean, transformed, query-ready version of the data.

This two-layer discipline means raw truth and processed data never get confused — a small design decision that pays off every time something needs debugging.

---

## Chapter 4 — The Refinery: From CSV to Parquet with AWS Glue

Raw CSV is fine for humans but slow and expensive for machines. This is where **AWS Glue** earns its place as the factory floor of the pipeline.

First, a **Glue Crawler** acted like a librarian — it read every file in the Bronze layer, automatically inferred the column names and data types, and wrote that schema into the **Glue Data Catalog**, cataloguing all five Bronze tables (with all 12 monthly claim partitions detected).

Then a **Glue ETL job** (running on Apache Spark under the hood) transformed every CSV into **Parquet** and wrote it to the Silver layer. Why Parquet? Because it is columnar and compressed: a query that needs only `claimed_amount` reads *only* that column, files shrink dramatically, and downstream query cost drops by roughly 80%. A second crawler then catalogued the five Silver tables.

The result: **claimsight_db now holds 10 catalogued tables** — 5 raw Bronze (CSV) and 5 refined Silver (Parquet) — ready for analysis.

---

## Chapter 5 — The Brain: Fraud Detection in Amazon Athena

With clean, catalogued data in place, **Amazon Athena** turns it into intelligence — running standard SQL directly on the S3 Parquet files, with no database server to manage. This is where raw claims become *decisions*.

At the core sits a **0–100 fraud risk scoring engine** that evaluates every one of the 154,500 claims against five independent signals — inflated amount, provider risk, prior rejection history, policy age at claim, and threshold gaming — then sorts each claim into a traffic-light band.

When run across the full dataset, the engine produced:

- 🟢 **Green (0–30): 143,187 claims** — clear to approve fast
- 🟡 **Amber (31–60): 11,187 claims** — flagged for review
- 🔴 **Red (61–100): 126 claims** — mandatory investigation

That single result *is* the point of ClaimSight: an impossible pile of 154,500 claims distilled into a **prioritised investigation queue of 11,313 claims**, with the 126 highest-risk cases sitting right at the top of the list.

Six SQL views make up the intelligence layer:

1. **`vw_claim_risk_score`** — the heart of the system. Combines the five fraud signals into a single 0–100 score and risk band for every claim.
2. **`vw_fraud_signal_classification`** — doesn't just flag a claim as risky, it names *why*: Duplicate, Inflated Billing, New Policy Claim, Threshold Gaming, or Diagnosis Mismatch.
3. **`vw_provider_anomaly`** — ranks every hospital, garage, and clinic by suspiciousness, exposing mills and blacklisted operators.
4. **`vw_policyholder_risk_profile`** — profiles claimants to surface serial and repeat offenders.
5. **`vw_fraud_exposure_summary`** — the executive headline: how many rupees of exposure sit in each risk band.
6. **`vw_investigation_queue`** — the operational payoff: a ranked, ready-to-action daily list of the highest-risk claims, so investigators know exactly what to open first.

This is the difference between a dashboard and a **decision-support system** — ClaimSight doesn't just show numbers, it tells an investigator what to do next.

---

## Chapter 6 — Making It Run Itself: Lambda + CloudWatch

A pipeline that needs a human to press "go" every morning isn't really automated. The final layer makes ClaimSight self-driving.

An **AWS Lambda** function acts as the pipeline's trigger — a robot that wakes on command and kicks off the Glue ETL job. It's wired two ways: **event-driven**, so the moment new claim data lands in the Bronze layer the pipeline reacts automatically, and **scheduled** via **Amazon CloudWatch / EventBridge** so the fraud scores can refresh on a daily cron. No logins, no manual steps — the system maintains itself.

---

## Under the Hood — Real Problems Solved

Building this end-to-end surfaced the kind of gritty issues that only show up when you actually ship a pipeline:

- **Everything arrives as text.** When Glue crawls CSV, it catalogues every column — even amounts and dates — as strings. The entire SQL layer had to defensively cast values (`TRY_CAST(... AS DOUBLE)`, `date_parse(...)`) before any arithmetic or date maths would work. A sharp reminder that *the data type you see* and *the data type the catalog stored* are not the same thing.

- **A join that quietly multiplied rows.** The provider-anomaly view originally joined the claims table twice, silently inflating every provider's totals. I traced the row explosion and refactored the duplicate join into a correlated subquery, restoring correct counts.

- **Stopping an infinite loop before it started.** The Lambda trigger fires whenever a file lands in S3 — but the ETL job *writes* files to S3 too. Left unscoped, the job's own output would re-trigger the job forever. Scoping the trigger to the `bronze/` prefix breaks the cycle, so only genuinely new raw data starts the pipeline.

- **Permissions are granular.** Scheduling the pipeline needed EventBridge rule-creation rights — which aren't included in CloudWatch's managed policy and had to be granted separately on the IAM user.

---

## The Architecture at a Glance

```
        Local Machine (Windows / Python)
        154,500 claims across 5 CSV files
                        │  upload
                        ▼
   ┌────────────────────────────────────────────┐
   │  AWS S3  —  BRONZE LAYER  (raw CSV)          │
   │  Immutable landing zone, partitioned by      │
   │  month:  claims/year=2024/month=01..12       │
   └────────────────────┬───────────────────────┘
                        │  Glue Crawler → infers schema
                        ▼
   ┌────────────────────────────────────────────┐
   │  AWS GLUE DATA CATALOG                        │
   │  Auto-discovered table definitions            │
   └────────────────────┬───────────────────────┘
                        │  Glue ETL (Spark):  CSV → Parquet
                        ▼
   ┌────────────────────────────────────────────┐
   │  AWS S3  —  SILVER LAYER  (clean Parquet)     │
   │  Columnar · compressed · query-ready          │
   └────────────────────┬───────────────────────┘
                        │  Athena runs SQL on Parquet
                        ▼
   ┌────────────────────────────────────────────┐
   │  AWS ATHENA  —  6 Fraud Detection Views       │
   │  0–100 risk scoring · fraud typing ·          │
   │  provider & policyholder profiling ·          │
   │  exposure summary · investigation queue       │
   └────────────────────────────────────────────┘
                        ▲
                        │  triggers + schedules the ETL
   ┌────────────────────────────────────────────┐
   │  AWS LAMBDA  +  CloudWatch (EventBridge)      │
   │  Event-driven on new data · daily cron refresh│
   └────────────────────────────────────────────┘
```

---

## Key Numbers

| Metric | Value |
|--------|-------|
| Total claims processed | **154,500** |
| Total claim value analysed | **~₹1,186 crore** |
| Fraud signals embedded | **~15%** (~23,000 claims) |
| Distinct fraud patterns | **7** |
| Blacklisted providers flagged | **23** |
| Provider mills identified | **15** |
| Red-band claims (investigate now) | **126** |
| Investigation queue (Red + Amber) | **11,313** |
| Tables catalogued in Glue | **10** (5 Bronze + 5 Silver) |
| Fraud-detection SQL views | **6** |
| Dataset size | **~36 MB** (5 CSV files) |
| Total AWS cost | **₹0** (Free Tier) |

---

## Tech Stack

**Cloud & Data Engineering**
AWS S3 · AWS Glue (Crawlers, Data Catalog, Spark ETL) · Amazon Athena · AWS Lambda · Amazon CloudWatch / EventBridge · AWS IAM

**Languages & Libraries**
Python · pandas · NumPy · Faker · SQL

**Architecture & Concepts**
Bronze–Silver medallion data lake · Parquet columnar storage · month-based partition pruning · serverless & event-driven automation · IAM least-privilege security · rule-based risk scoring

---

## What This Project Demonstrates

- **End-to-end AWS data engineering** — from raw ingestion to an automated, serverless analytics pipeline.
- **Data lake design** — medallion (Bronze–Silver) architecture, partitioning, and CSV→Parquet optimisation.
- **Analytical SQL at scale** — complex fraud-detection logic using CTEs, window functions, and multi-table joins in Athena, with careful handling of Glue's string-typed columns.
- **Automation & orchestration** — event-driven and scheduled execution with Lambda and CloudWatch, including safe trigger scoping to prevent re-processing loops.
- **Domain modelling** — a realistic, benchmark-calibrated view of the Indian insurance fraud landscape.

---

*ClaimSight — turning 154,500 raw claims into a prioritised fraud investigation queue of 11,313, automatically, on AWS.*