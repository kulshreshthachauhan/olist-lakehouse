# Architecture

```mermaid
flowchart LR
  A[Kaggle CSVs] -->|manual upload| B[(UC Volume<br/>workspace.olist.landing)]
  B -->|read_files, streaming| C[Bronze<br/>bronze_* tables]
  C --> D[Silver<br/>typed + rules R1-R10]
  D -->|reject reasons| Q[(quarantine_* tables)]
  D --> E[Gold<br/>dim_*, fact_order_items, agg_*]
  E --> F[AI/BI dashboard]
  C --> G[dq_results<br/>sql/quality/checks.sql]
  D --> G
  E --> G
```

## Design decisions

- **One pipeline, one schema.** Free Edition allows one active Lakeflow pipeline per pipeline type. Bronze, silver and gold therefore share one pipeline and one schema (`workspace.olist`). Table prefixes show the layer.
- **Bronze keeps every value as a string.** Types are applied in silver, so a bad value stays visible and gets a reason code. It is never silently nulled at ingest.
- **Silver and gold are materialized views; bronze is streaming.** The dataset is static, so recomputing silver and gold is simple and cheap. Bronze uses streaming tables so new files are picked up incrementally.
- **Quarantine instead of drop.** Every row is accounted for, and the reconciliation checks prove it.
- **Customer key.** `dim_customer` is keyed on `customer_unique_id`, which identifies a person. `customer_id` changes with every order.
- **Gold grain.** `fact_order_items` has one row per order item. The aggregates are built from it.

## Gold tables

| Table | Grain | Purpose |
| --- | --- | --- |
| `dim_customer` | customer_unique_id | Location, eligible order count, repeat-buyer flag |
| `dim_seller` | seller_id | Seller location |
| `dim_product` | product_id | English category, untranslated flag |
| `fact_order_items` | order item | GMV, delivery flags, review score |
| `agg_daily_gmv` | day | GMV, orders, average order value |
| `agg_category_monthly` | month and category | GMV, orders, average review |
| `agg_seller_scorecard` | seller | GMV, on-time rate, average review |
| `agg_repeat_buyers` | first-purchase month | New buyers, repeat buyers, repeat rate |
| `agg_payment_mix` | payment type and installment band | Payment value and order count |
