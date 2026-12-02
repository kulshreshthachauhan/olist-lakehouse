-- AI/BI dashboard datasets. Add each query as a dataset, then one tile per dataset.
-- If your catalog is not "workspace", change it in every query below.

-- KPI: eligible GMV (BRL)
SELECT round(sum(gmv), 0) AS gmv_brl
FROM workspace.olist.agg_daily_gmv;

-- KPI: orders
SELECT sum(orders) AS orders
FROM workspace.olist.agg_daily_gmv;

-- KPI: average order value (BRL)
SELECT round(sum(gmv) / sum(orders), 2) AS avg_order_value
FROM workspace.olist.agg_daily_gmv;

-- KPI: on-time delivery rate (order level, delivered and revenue-eligible)
SELECT round(avg(CASE WHEN is_late THEN 0.0 ELSE 1.0 END), 3) AS on_time_rate
FROM workspace.olist.silver_orders
WHERE is_delivered AND is_revenue_eligible;

-- Tile: GMV trend by day
SELECT order_date, gmv, orders
FROM workspace.olist.agg_daily_gmv
ORDER BY order_date;

-- Tile: top 10 categories by GMV
SELECT category_en, round(sum(gmv), 0) AS gmv_brl
FROM workspace.olist.agg_category_monthly
GROUP BY category_en
ORDER BY gmv_brl DESC
LIMIT 10;

-- Tile: on-time rate by seller state (simple average across sellers, not order-weighted)
SELECT seller_state, round(avg(on_time_rate), 3) AS on_time_rate, count(*) AS sellers
FROM workspace.olist.agg_seller_scorecard
GROUP BY seller_state
ORDER BY on_time_rate;

-- Tile: repeat-buyer rate by first-purchase cohort
SELECT cohort_month, new_buyers, repeat_rate
FROM workspace.olist.agg_repeat_buyers
ORDER BY cohort_month;

-- Tile: payment mix
SELECT payment_type, installment_band, orders, round(payment_value, 0) AS payment_value
FROM workspace.olist.agg_payment_mix
ORDER BY payment_value DESC;

-- Tile: data quality status
SELECT check_name, failing_rows, status, checked_at
FROM workspace.olist.dq_results
ORDER BY status DESC, check_name;
