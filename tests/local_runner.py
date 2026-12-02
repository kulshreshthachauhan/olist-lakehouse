"""Run the pipeline SQL locally in DuckDB against the fixtures in tests/fixtures.

What this checks: the business-rule logic in sql/pipeline/02_silver.sql and 03_gold.sql,
and the checks in sql/quality/checks.sql.

What it does not check: execution on Databricks (Lakeflow, read_files, expectations, Unity Catalog).
Those only run in the workspace. Locally:
  - bronze is replaced by reading the fixture CSVs (all columns as strings, empty values as NULL)
  - CREATE OR REFRESH ... AS becomes CREATE OR REPLACE TABLE ... AS, and EXPECT clauses are dropped
  - datediff(end, start) becomes date_diff('day', start, end)
  - USE CATALOG and USE SCHEMA statements are skipped
"""

import re
from pathlib import Path

import duckdb

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "tests" / "fixtures"

BRONZE_FILES = {
    "bronze_orders": "olist_orders_dataset.csv",
    "bronze_order_items": "olist_order_items_dataset.csv",
    "bronze_order_payments": "olist_order_payments_dataset.csv",
    "bronze_order_reviews": "olist_order_reviews_dataset.csv",
    "bronze_customers": "olist_customers_dataset.csv",
    "bronze_sellers": "olist_sellers_dataset.csv",
    "bronze_products": "olist_products_dataset.csv",
    "bronze_category_translation": "product_category_name_translation.csv",
    "bronze_geolocation": "olist_geolocation_dataset.csv",
}

SQL_FILES = [
    "sql/pipeline/02_silver.sql",
    "sql/pipeline/03_gold.sql",
    "sql/quality/checks.sql",
]

_CREATE = re.compile(
    r"CREATE OR REFRESH (?:STREAMING TABLE|MATERIALIZED VIEW)\s+(\w+)(?:\s*\(.*?\))?\s*AS\b",
    re.S,
)
_DATEDIFF = re.compile(r"datediff\((\w+),\s*(\w+)\)")


def split_statements(text):
    kept = [line for line in text.splitlines() if not line.lstrip().startswith("--")]
    return [stmt.strip() for stmt in "\n".join(kept).split(";") if stmt.strip()]


def to_duckdb(stmt):
    stmt = _CREATE.sub(r"CREATE OR REPLACE TABLE \1 AS", stmt)
    return _DATEDIFF.sub(r"date_diff('day', \2, \1)", stmt)


def build_warehouse():
    con = duckdb.connect(":memory:")
    for table, fname in BRONZE_FILES.items():
        con.execute(
            f"CREATE OR REPLACE TABLE {table} AS "
            f"SELECT * FROM read_csv('{FIXTURES / fname}', header=true, all_varchar=true, nullstr='')"
        )
    for rel in SQL_FILES:
        for stmt in split_statements((ROOT / rel).read_text(encoding="utf-8")):
            if re.match(r"(?i)use\s", stmt):
                continue
            con.execute(to_duckdb(stmt))
    return con


if __name__ == "__main__":
    warehouse = build_warehouse()
    for name, status, failing in warehouse.execute(
        "SELECT check_name, status, failing_rows FROM dq_results ORDER BY status DESC, check_name"
    ).fetchall():
        print(f"{status:5} {failing:>3}  {name}")
