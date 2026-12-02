-- Run once in a Free Edition SQL editor or notebook.
-- Assumes the default catalog is named workspace. If yours differs, change it here
-- and in the bronze file paths in sql/pipeline/01_bronze.sql.

CREATE SCHEMA IF NOT EXISTS workspace.olist;
CREATE VOLUME IF NOT EXISTS workspace.olist.landing;

-- Then upload the 9 Olist CSVs (original file names) to:
--   /Volumes/workspace/olist/landing/
