# Olist Lakehouse: medallion pipeline on Databricks

A data engineering project built on the public Olist Brazilian e-commerce dataset (about 100,000 orders from 2016 to 2018). It ingests the raw CSVs into Unity Catalog, cleans them in a Silver layer that applies 10 business rules and quarantines rejected rows with reason codes, publishes a Gold star schema, checks the result with reconciliation queries, and feeds an AI/BI dashboard. It is designed to run on Databricks Free Edition.

**Status:** The business-rule SQL is tested locally with DuckDB against small fixtures (`pytest`). It has not yet been run on a Databricks workspace. See the first-run checklist below.

## Repo layout

```
sql/00_setup.sql              schema and volume (run once)
sql/pipeline/01_bronze.sql    raw CSV -> bronze streaming tables
sql/pipeline/02_silver.sql    typed and cleaned tables, rules R1-R10, quarantine tables
sql/pipeline/03_gold.sql      dimensions, fact table and aggregates for the dashboard
sql/quality/checks.sql        reconciliation and integrity checks -> dq_results
dashboard/queries.sql         dataset queries for the AI/BI dashboard
docs/architecture.md          diagram and design decisions
docs/business_rules.md        the 10 silver rules with reason codes
tests/                        local DuckDB harness, fixtures and known-answer tests
```

## Validation approach

1. **Reject, don't drop.** Each rule writes a reason code. Failing rows go to `quarantine_*` tables, so every bronze row ends up in silver or in quarantine.
2. **Reconciliation.** `sql/quality/checks.sql` checks that bronze equals silver plus quarantine for each entity, that GMV in gold matches silver, and that every fact key exists in its dimension. Results are written to `dq_results`.
3. **Pipeline expectations.** Lakeflow expectations guard keys and value ranges, and one warn-only expectation watches delivery outliers.
4. **Local known-answer tests.** `pytest` runs the same SQL against fixtures whose correct results are worked out by hand.

## Run it on Databricks Free Edition

1. Sign in to Free Edition. Open a SQL editor or notebook and run `sql/00_setup.sql`.
2. Download the Olist dataset from Kaggle (`olistbr/brazilian-ecommerce`) to your computer and unzip it. Upload the 9 CSVs to `/Volumes/workspace/olist/landing/` through Catalog Explorer, keeping the original file names.
3. Create a pipeline: Lakeflow Spark Declarative Pipelines, SQL, serverless, catalog `workspace`, target schema `olist`. Add the `sql/pipeline` folder as its source code.
4. Run the pipeline. Then open `sql/quality/checks.sql` and run it on a SQL warehouse. Every row in `dq_results` should say PASS.
5. Build the dashboard from `dashboard/queries.sql`: add each query as a dataset, then add a tile for each one.
6. Optional: schedule the pipeline, then the checks, then the dashboard refresh as a Job.

The Olist data is licensed CC BY-NC-SA 4.0, so do not commit the raw CSVs. `.gitignore` already excludes `data/`.

## Run the local tests (Windows cmd)

```
python -m venv .venv
.venv\Scripts\activate.bat
pip install -r requirements-dev.txt
pytest -q
```

## First-run checklist (not yet verified on Databricks)

- `_metadata.file_path` and the `read_files` options in `01_bronze.sql`.
- The Lakeflow expectation syntax in `02_silver.sql`.
- Reject counts on the real data. The fixtures are synthetic, so the local tests prove the logic but not the real-data outcomes. After the first run, check the quarantine counts. If one rule rejects far more rows than you expect, review its threshold before you publish any numbers.
- Dashboard queries on the SQL warehouse you choose.

## Assumptions

- The default catalog is `workspace`. If yours is different, change it in `00_setup.sql` and in the bronze paths.
- GMV is item price plus freight value, in BRL, on revenue-eligible orders.
- Delivery outlier threshold: 180 days. Payment tolerance: the greater of R$0.01 or 1% of the order value. Brazil bounds: latitude -34 to 6, longitude -74 to -34.

## Resume bullets (fill in the brackets after the first real run)

- Built a medallion lakehouse on Databricks Unity Catalog that ingests 9 Olist tables ([N] orders) using Lakeflow Spark Declarative Pipelines and SQL.
- Implemented 10 Silver business rules with reason-coded quarantine. [X]% of bronze rows pass, and every rejected row is kept with its reason.
- Added [N] reconciliation and integrity checks that run as a Job task. All pass on the latest run.
- Published a Gold star schema and an AI/BI dashboard tracking GMV, on-time delivery and repeat-buyer rate.

## License

- Code: MIT (see `LICENSE`).
- Data: not included. The Olist dataset is licensed CC BY-NC-SA 4.0. Download it from Kaggle and follow its terms.
