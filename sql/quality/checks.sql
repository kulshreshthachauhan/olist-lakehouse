-- Data quality and reconciliation checks. One row per check. PASS means failing_rows = 0.
-- Run as a SQL task after the pipeline finishes. dq_results is overwritten on each run.

USE CATALOG workspace;
USE SCHEMA olist;

CREATE OR REPLACE TABLE dq_results AS
SELECT
  check_name,
  failing_rows,
  CASE WHEN failing_rows = 0 THEN 'PASS' ELSE 'FAIL' END AS status,
  current_timestamp AS checked_at
FROM (
  -- Reconciliation: every bronze row is either in silver or in quarantine.
  SELECT 'bronze_orders_unique_order_id' AS check_name,
         (SELECT count(*) - count(DISTINCT order_id) FROM bronze_orders) AS failing_rows
  UNION ALL
  SELECT 'orders_reconcile_bronze',
         abs((SELECT count(*) FROM bronze_orders) - (SELECT count(*) FROM silver_orders) - (SELECT count(*) FROM quarantine_orders))
  UNION ALL
  SELECT 'order_items_reconcile_bronze',
         abs((SELECT count(*) FROM bronze_order_items) - (SELECT count(*) FROM silver_order_items) - (SELECT count(*) FROM quarantine_order_items))
  UNION ALL
  SELECT 'order_payments_reconcile_bronze',
         abs((SELECT count(*) FROM bronze_order_payments) - (SELECT count(*) FROM silver_order_payments) - (SELECT count(*) FROM quarantine_order_payments))
  UNION ALL
  SELECT 'customers_reconcile_bronze',
         abs((SELECT count(*) FROM bronze_customers) - (SELECT count(*) FROM silver_customers) - (SELECT count(*) FROM quarantine_customers))
  UNION ALL
  SELECT 'reviews_reconcile_bronze',
         abs((SELECT count(*) FROM bronze_order_reviews) - (SELECT count(*) FROM silver_reviews) - (SELECT count(*) FROM quarantine_reviews))
  UNION ALL
  SELECT 'geolocation_points_reconcile_bronze',
         abs((SELECT count(*) FROM bronze_geolocation) - (SELECT coalesce(sum(n_points), 0) FROM silver_geolocation) - (SELECT count(*) FROM quarantine_geolocation))
  -- Silver rule checks. These should never fail once quarantine has run.
  UNION ALL
  SELECT 'silver_orders_key_not_null', (SELECT count(*) FROM silver_orders WHERE order_id IS NULL)
  UNION ALL
  SELECT 'delivered_orders_have_delivery_date', (SELECT count(*) FROM silver_orders WHERE order_status = 'delivered' AND delivered_at IS NULL)
  UNION ALL
  SELECT 'silver_payments_within_tolerance', (SELECT count(*) FROM silver_orders WHERE abs(payments_total - items_total) > greatest(0.01, 0.01 * items_total))
  UNION ALL
  SELECT 'silver_orders_customer_exists', (SELECT count(*) FROM silver_orders o WHERE NOT EXISTS (SELECT 1 FROM silver_customers c WHERE c.customer_id = o.customer_id))
  UNION ALL
  SELECT 'silver_reviews_score_in_range', (SELECT count(*) FROM silver_reviews WHERE review_score IS NULL OR review_score NOT BETWEEN 1 AND 5)
  UNION ALL
  SELECT 'silver_reviews_one_per_order', (SELECT count(*) FROM (SELECT order_id FROM silver_reviews GROUP BY order_id HAVING count(*) > 1) d)
  UNION ALL
  SELECT 'silver_geolocation_inside_brazil', (SELECT count(*) FROM silver_geolocation WHERE lat NOT BETWEEN -34.0 AND 6.0 OR lng NOT BETWEEN -74.0 AND -34.0)
  UNION ALL
  SELECT 'silver_customers_unique_id_present', (SELECT count(*) FROM silver_customers WHERE customer_unique_id IS NULL)
  -- Gold checks.
  UNION ALL
  SELECT 'canceled_or_unavailable_not_in_revenue', (SELECT count(*) FROM fact_order_items WHERE is_revenue_eligible AND order_status IN ('canceled', 'unavailable'))
  UNION ALL
  SELECT 'gold_daily_gmv_matches_fact',
         CASE WHEN abs((SELECT coalesce(sum(gmv), 0) FROM agg_daily_gmv) - (SELECT coalesce(sum(gmv), 0) FROM fact_order_items WHERE is_revenue_eligible)) > 0.05 THEN 1 ELSE 0 END
  UNION ALL
  SELECT 'gold_category_gmv_matches_fact',
         CASE WHEN abs((SELECT coalesce(sum(gmv), 0) FROM agg_category_monthly) - (SELECT coalesce(sum(gmv), 0) FROM fact_order_items WHERE is_revenue_eligible)) > 0.05 THEN 1 ELSE 0 END
  UNION ALL
  SELECT 'fact_seller_exists', (SELECT count(*) FROM fact_order_items f WHERE NOT EXISTS (SELECT 1 FROM dim_seller s WHERE s.seller_id = f.seller_id))
  UNION ALL
  SELECT 'fact_product_exists', (SELECT count(*) FROM fact_order_items f WHERE NOT EXISTS (SELECT 1 FROM dim_product p WHERE p.product_id = f.product_id))
  UNION ALL
  SELECT 'fact_customer_exists', (SELECT count(*) FROM fact_order_items f WHERE NOT EXISTS (SELECT 1 FROM dim_customer c WHERE c.customer_unique_id = f.customer_unique_id))
) AS checks;
