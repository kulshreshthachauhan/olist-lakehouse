-- Bronze: raw Olist CSVs as streaming tables. Every column stays a string.
-- Types are applied in silver, so no source value is rewritten at ingest.
-- Files live in the UC volume created by sql/00_setup.sql.

CREATE OR REFRESH STREAMING TABLE bronze_orders AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_orders_dataset.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_order_items AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_order_items_dataset.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_order_payments AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_order_payments_dataset.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_order_reviews AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_order_reviews_dataset.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_customers AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_customers_dataset.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_sellers AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_sellers_dataset.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_products AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_products_dataset.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_category_translation AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/product_category_name_translation.csv', format => 'csv', header => true);

CREATE OR REFRESH STREAMING TABLE bronze_geolocation AS
SELECT *, _metadata.file_path AS _source_file, current_timestamp AS _ingested_at
FROM STREAM read_files('/Volumes/workspace/olist/landing/olist_geolocation_dataset.csv', format => 'csv', header => true);
