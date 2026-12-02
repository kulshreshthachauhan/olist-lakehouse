-- Silver: typed, cleaned, with business rules R1-R10 (see docs/business_rules.md).
--
-- Pattern for each entity:
--   <entity>_checked     every bronze row with reject_reason (NULL means the row passes)
--   silver_<entity>      rows that pass
--   quarantine_<entity>  rows that fail, with reason codes kept for review
-- Definitions appear in dependency order, so the local test runner can execute them top to bottom.

-- R7: category normalization (a normalization, not a reject rule)
CREATE OR REFRESH MATERIALIZED VIEW silver_products AS
SELECT
  p.product_id,
  COALESCE(
    NULLIF(trim(t.product_category_name_english), ''),
    NULLIF(trim(p.product_category_name), ''),
    'uncategorized'
  ) AS category_en,
  (t.product_category_name_english IS NULL AND NULLIF(trim(p.product_category_name), '') IS NOT NULL) AS category_untranslated,
  try_cast(p.product_weight_g AS DOUBLE) AS weight_g,
  try_cast(p.product_photos_qty AS INT) AS photos_qty
FROM bronze_products p
LEFT JOIN bronze_category_translation t
  ON trim(p.product_category_name) = trim(t.product_category_name);

CREATE OR REFRESH MATERIALIZED VIEW silver_sellers AS
SELECT
  seller_id,
  trim(seller_city) AS seller_city,
  upper(trim(seller_state)) AS seller_state
FROM bronze_sellers;

-- R8: customer identity. customer_id changes per order; customer_unique_id is the person.
CREATE OR REFRESH MATERIALIZED VIEW silver_customers_checked AS
SELECT
  customer_id,
  NULLIF(trim(customer_unique_id), '') AS customer_unique_id,
  upper(trim(customer_state)) AS customer_state,
  trim(customer_city) AS customer_city,
  CASE WHEN NULLIF(trim(customer_unique_id), '') IS NULL THEN 'missing_customer_unique_id' END AS reject_reason
FROM bronze_customers;

CREATE OR REFRESH MATERIALIZED VIEW silver_customers
  (
    CONSTRAINT customer_id_present EXPECT (customer_id IS NOT NULL) ON VIOLATION FAIL UPDATE
  )
AS
SELECT customer_id, customer_unique_id, customer_state, customer_city
FROM silver_customers_checked
WHERE reject_reason IS NULL;

CREATE OR REFRESH MATERIALIZED VIEW quarantine_customers AS
SELECT customer_id, customer_unique_id, customer_state, customer_city, reject_reason
FROM silver_customers_checked
WHERE reject_reason IS NOT NULL;

-- R10: geolocation. Reject points outside Brazil, then keep one centroid per 5-digit zip prefix.
CREATE OR REFRESH MATERIALIZED VIEW silver_geolocation_checked AS
WITH typed AS (
  SELECT
    lpad(trim(geolocation_zip_code_prefix), 5, '0') AS zip_prefix,
    try_cast(geolocation_lat AS DOUBLE) AS lat,
    try_cast(geolocation_lng AS DOUBLE) AS lng
  FROM bronze_geolocation
)
SELECT
  zip_prefix,
  lat,
  lng,
  CASE
    WHEN lat IS NULL OR lng IS NULL THEN 'invalid_coordinates'
    WHEN NOT (lat BETWEEN -34.0 AND 6.0 AND lng BETWEEN -74.0 AND -34.0) THEN 'outside_brazil_bounds'
  END AS reject_reason
FROM typed;

CREATE OR REFRESH MATERIALIZED VIEW silver_geolocation AS
SELECT zip_prefix, avg(lat) AS lat, avg(lng) AS lng, count(*) AS n_points
FROM silver_geolocation_checked
WHERE reject_reason IS NULL
GROUP BY zip_prefix;

CREATE OR REFRESH MATERIALIZED VIEW quarantine_geolocation AS
SELECT zip_prefix, lat, lng, reject_reason
FROM silver_geolocation_checked
WHERE reject_reason IS NOT NULL;

-- Orders: R1 (flag), R2 (status), R3 (duration), R4 (on time), R5 (payment), unknown_customer (cascade from R8).
CREATE OR REFRESH MATERIALIZED VIEW silver_orders_checked AS
WITH typed AS (
  SELECT
    order_id,
    customer_id,
    lower(trim(order_status)) AS order_status,
    try_cast(order_purchase_timestamp AS TIMESTAMP) AS purchased_at,
    try_cast(order_delivered_customer_date AS TIMESTAMP) AS delivered_at,
    try_cast(order_estimated_delivery_date AS TIMESTAMP) AS estimated_delivery_at
  FROM bronze_orders
),
item_totals AS (
  SELECT order_id, sum(try_cast(price AS DOUBLE) + try_cast(freight_value AS DOUBLE)) AS items_total
  FROM bronze_order_items
  GROUP BY order_id
),
payment_totals AS (
  SELECT order_id, sum(try_cast(payment_value AS DOUBLE)) AS payments_total
  FROM bronze_order_payments
  GROUP BY order_id
),
measured AS (
  SELECT
    t.*,
    i.items_total,
    p.payments_total,
    datediff(delivered_at, purchased_at) AS delivery_days
  FROM typed t
  LEFT JOIN item_totals i ON i.order_id = t.order_id
  LEFT JOIN payment_totals p ON p.order_id = t.order_id
)
SELECT
  m.*,
  NULLIF(concat_ws(', ',
    CASE WHEN m.order_status IS NULL
           OR m.order_status NOT IN ('created', 'approved', 'invoiced', 'processing', 'shipped', 'delivered', 'unavailable', 'canceled')
         THEN 'unknown_status' END,
    CASE WHEN m.order_status = 'delivered' AND m.delivered_at IS NULL THEN 'delivered_without_delivery_date' END,
    CASE WHEN m.purchased_at IS NULL THEN 'missing_purchase_timestamp' END,
    CASE WHEN m.delivery_days < 0 THEN 'negative_delivery_duration' END,
    CASE WHEN c.customer_id IS NULL THEN 'unknown_customer' END,
    CASE WHEN m.items_total IS NULL OR m.payments_total IS NULL
           OR abs(m.payments_total - m.items_total) > greatest(0.01, 0.01 * m.items_total)
         THEN 'payment_reconciliation_failed' END
  ), '') AS reject_reason
FROM measured m
LEFT JOIN silver_customers c ON c.customer_id = m.customer_id;

CREATE OR REFRESH MATERIALIZED VIEW silver_orders
  (
    CONSTRAINT order_id_present EXPECT (order_id IS NOT NULL) ON VIOLATION FAIL UPDATE,
    CONSTRAINT purchased_at_present EXPECT (purchased_at IS NOT NULL) ON VIOLATION FAIL UPDATE,
    CONSTRAINT delivery_outlier_watch EXPECT (NOT is_delivery_outlier)
  )
AS
SELECT
  order_id,
  customer_id,
  order_status,
  purchased_at,
  delivered_at,
  estimated_delivery_at,
  items_total,
  payments_total,
  delivery_days,
  order_status NOT IN ('canceled', 'unavailable') AS is_revenue_eligible,
  order_status = 'delivered' AS is_delivered,
  COALESCE(order_status = 'delivered' AND CAST(delivered_at AS DATE) > CAST(estimated_delivery_at AS DATE), false) AS is_late,
  COALESCE(delivery_days > 180, false) AS is_delivery_outlier
FROM silver_orders_checked
WHERE reject_reason IS NULL;

CREATE OR REFRESH MATERIALIZED VIEW quarantine_orders AS
SELECT order_id, customer_id, order_status, purchased_at, delivered_at, items_total, payments_total, reject_reason
FROM silver_orders_checked
WHERE reject_reason IS NOT NULL;

-- R6: item validity. Items whose order was quarantined get order_quarantined (cascade).
CREATE OR REFRESH MATERIALIZED VIEW silver_order_items_checked AS
WITH typed AS (
  SELECT
    order_id,
    try_cast(order_item_id AS INT) AS order_item_id,
    product_id,
    seller_id,
    try_cast(price AS DOUBLE) AS price,
    try_cast(freight_value AS DOUBLE) AS freight_value,
    try_cast(shipping_limit_date AS TIMESTAMP) AS shipping_limit_at
  FROM bronze_order_items
)
SELECT
  t.*,
  NULLIF(concat_ws(', ',
    CASE WHEN t.price IS NULL OR t.price <= 0 THEN 'invalid_price' END,
    CASE WHEN t.freight_value IS NULL OR t.freight_value < 0 THEN 'invalid_freight' END,
    CASE WHEN s.seller_id IS NULL THEN 'unknown_seller' END,
    CASE WHEN p.product_id IS NULL THEN 'unknown_product' END,
    CASE WHEN o.order_id IS NULL THEN 'order_quarantined' END
  ), '') AS reject_reason
FROM typed t
LEFT JOIN silver_sellers s ON s.seller_id = t.seller_id
LEFT JOIN silver_products p ON p.product_id = t.product_id
LEFT JOIN silver_orders o ON o.order_id = t.order_id;

CREATE OR REFRESH MATERIALIZED VIEW silver_order_items
  (
    CONSTRAINT price_positive EXPECT (price > 0) ON VIOLATION FAIL UPDATE
  )
AS
SELECT order_id, order_item_id, product_id, seller_id, price, freight_value, shipping_limit_at,
       price + freight_value AS gmv
FROM silver_order_items_checked
WHERE reject_reason IS NULL;

CREATE OR REFRESH MATERIALIZED VIEW quarantine_order_items AS
SELECT order_id, order_item_id, product_id, seller_id, price, freight_value, reject_reason
FROM silver_order_items_checked
WHERE reject_reason IS NOT NULL;

-- Payments: cascade from quarantined orders. Totals are reconciled in R5 above.
CREATE OR REFRESH MATERIALIZED VIEW silver_order_payments_checked AS
SELECT
  pay.order_id,
  try_cast(pay.payment_sequential AS INT) AS payment_sequential,
  lower(trim(pay.payment_type)) AS payment_type,
  try_cast(pay.payment_installments AS INT) AS payment_installments,
  try_cast(pay.payment_value AS DOUBLE) AS payment_value,
  CASE WHEN o.order_id IS NULL THEN 'order_quarantined' END AS reject_reason
FROM bronze_order_payments pay
LEFT JOIN silver_orders o ON o.order_id = pay.order_id;

CREATE OR REFRESH MATERIALIZED VIEW silver_order_payments AS
SELECT order_id, payment_sequential, payment_type, payment_installments, payment_value
FROM silver_order_payments_checked
WHERE reject_reason IS NULL;

CREATE OR REFRESH MATERIALIZED VIEW quarantine_order_payments AS
SELECT order_id, payment_sequential, payment_type, payment_value, reject_reason
FROM silver_order_payments_checked
WHERE reject_reason IS NOT NULL;

-- R9: latest valid review per order. Invalid scores are rejected first; then the newest valid review wins.
CREATE OR REFRESH MATERIALIZED VIEW silver_reviews_checked AS
WITH typed AS (
  SELECT
    review_id,
    order_id,
    try_cast(review_score AS INT) AS review_score,
    try_cast(review_answer_timestamp AS TIMESTAMP) AS answered_at
  FROM bronze_order_reviews
),
checked AS (
  SELECT
    r.review_id,
    r.order_id,
    r.review_score,
    r.answered_at,
    NULLIF(concat_ws(', ',
      CASE WHEN r.review_score IS NULL OR r.review_score < 1 OR r.review_score > 5 THEN 'invalid_score' END,
      CASE WHEN o.order_id IS NULL THEN 'order_quarantined' END
    ), '') AS reject_reason
  FROM typed r
  LEFT JOIN silver_orders o ON o.order_id = r.order_id
)
SELECT
  checked.*,
  row_number() OVER (
    PARTITION BY order_id
    ORDER BY (reject_reason IS NOT NULL) ASC, answered_at DESC NULLS LAST, review_id
  ) AS rn
FROM checked;

CREATE OR REFRESH MATERIALIZED VIEW silver_reviews
  (
    CONSTRAINT score_in_range EXPECT (review_score BETWEEN 1 AND 5) ON VIOLATION FAIL UPDATE
  )
AS
SELECT review_id, order_id, review_score, answered_at
FROM silver_reviews_checked
WHERE reject_reason IS NULL AND rn = 1;

CREATE OR REFRESH MATERIALIZED VIEW quarantine_reviews AS
SELECT review_id, order_id, review_score, answered_at,
       COALESCE(reject_reason, 'superseded_by_newer_review') AS reject_reason
FROM silver_reviews_checked
WHERE reject_reason IS NOT NULL OR rn > 1;
