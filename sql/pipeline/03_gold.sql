-- Gold: star-schema dimensions and fact table, plus aggregates for the dashboard.
-- Revenue means gmv (item price plus freight) on orders where is_revenue_eligible is true.

-- Customer dimension keyed on the person (customer_unique_id), not on the per-order customer_id.
CREATE OR REFRESH MATERIALIZED VIEW dim_customer AS
SELECT
  c.customer_unique_id,
  max(c.customer_state) AS customer_state,
  max(c.customer_city) AS customer_city,
  count(DISTINCT o.order_id) AS eligible_orders,
  min(o.purchased_at) AS first_purchase_at,
  count(DISTINCT o.order_id) > 1 AS is_repeat_buyer
FROM silver_customers c
LEFT JOIN silver_orders o
  ON o.customer_id = c.customer_id
 AND o.is_revenue_eligible
GROUP BY c.customer_unique_id;

CREATE OR REFRESH MATERIALIZED VIEW dim_seller AS
SELECT seller_id, seller_city, seller_state
FROM silver_sellers;

CREATE OR REFRESH MATERIALIZED VIEW dim_product AS
SELECT product_id, category_en, category_untranslated, weight_g, photos_qty
FROM silver_products;

-- Fact at order-item grain.
CREATE OR REFRESH MATERIALIZED VIEW fact_order_items AS
SELECT
  i.order_id,
  i.order_item_id,
  i.product_id,
  i.seller_id,
  c.customer_unique_id,
  o.order_status,
  o.purchased_at,
  CAST(o.purchased_at AS DATE) AS order_date,
  o.is_revenue_eligible,
  o.is_delivered,
  o.is_late,
  i.price,
  i.freight_value,
  i.gmv,
  r.review_score
FROM silver_order_items i
JOIN silver_orders o ON o.order_id = i.order_id
JOIN silver_customers c ON c.customer_id = o.customer_id
LEFT JOIN silver_reviews r ON r.order_id = i.order_id;

CREATE OR REFRESH MATERIALIZED VIEW agg_daily_gmv AS
SELECT
  order_date,
  count(DISTINCT order_id) AS orders,
  count(*) AS items,
  sum(gmv) AS gmv,
  sum(gmv) / count(DISTINCT order_id) AS avg_order_value
FROM fact_order_items
WHERE is_revenue_eligible
GROUP BY order_date;

CREATE OR REFRESH MATERIALIZED VIEW agg_category_monthly AS
SELECT
  CAST(date_trunc('month', f.order_date) AS DATE) AS order_month,
  p.category_en,
  count(DISTINCT f.order_id) AS orders,
  sum(f.gmv) AS gmv,
  avg(f.review_score) AS avg_review_score
FROM fact_order_items f
JOIN dim_product p ON p.product_id = f.product_id
WHERE f.is_revenue_eligible
GROUP BY CAST(date_trunc('month', f.order_date) AS DATE), p.category_en;

-- on_time_rate is averaged over items, not orders. avg_review_score is item-weighted.
CREATE OR REFRESH MATERIALIZED VIEW agg_seller_scorecard AS
SELECT
  f.seller_id,
  s.seller_state,
  count(DISTINCT f.order_id) AS orders,
  sum(f.gmv) AS gmv,
  avg(CASE WHEN f.is_delivered THEN CASE WHEN f.is_late THEN 0.0 ELSE 1.0 END END) AS on_time_rate,
  avg(f.review_score) AS avg_review_score
FROM fact_order_items f
JOIN dim_seller s ON s.seller_id = f.seller_id
WHERE f.is_revenue_eligible
GROUP BY f.seller_id, s.seller_state;

CREATE OR REFRESH MATERIALIZED VIEW agg_repeat_buyers AS
SELECT
  CAST(date_trunc('month', first_purchase_at) AS DATE) AS cohort_month,
  count(*) AS new_buyers,
  sum(CASE WHEN is_repeat_buyer THEN 1 ELSE 0 END) AS repeat_buyers,
  avg(CASE WHEN is_repeat_buyer THEN 1.0 ELSE 0.0 END) AS repeat_rate
FROM dim_customer
WHERE first_purchase_at IS NOT NULL
GROUP BY CAST(date_trunc('month', first_purchase_at) AS DATE);

CREATE OR REFRESH MATERIALIZED VIEW agg_payment_mix AS
WITH banded AS (
  SELECT
    p.order_id,
    p.payment_type,
    p.payment_value,
    CASE
      WHEN p.payment_installments IS NULL THEN 'unknown'
      WHEN p.payment_installments <= 1 THEN '1x'
      WHEN p.payment_installments <= 6 THEN '2-6x'
      ELSE '7x+'
    END AS installment_band
  FROM silver_order_payments p
  JOIN silver_orders o ON o.order_id = p.order_id
  WHERE o.is_revenue_eligible
)
SELECT
  payment_type,
  installment_band,
  count(DISTINCT order_id) AS orders,
  sum(payment_value) AS payment_value
FROM banded
GROUP BY payment_type, installment_band;
