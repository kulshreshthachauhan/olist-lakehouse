# Silver business rules

Each rule is implemented in `sql/pipeline/02_silver.sql`. Reject rules write a reason code to `reject_reason`. Rows with a reason go to a `quarantine_*` table. Flag rules keep the row and add a column.

| ID | Rule | Type | Logic | Output |
| --- | --- | --- | --- | --- |
| R1 | Revenue eligibility | Flag | Canceled and unavailable orders are not revenue. | `is_revenue_eligible` |
| R2 | Status consistency | Reject | Status must be one of the 8 known values. An order marked delivered must have a delivery timestamp. | `unknown_status`, `delivered_without_delivery_date` |
| R3 | Delivery duration | Reject and flag | Delivery before purchase is rejected. Durations over 180 days are flagged. | `negative_delivery_duration`, `is_delivery_outlier` |
| R4 | On-time delivery | Flag | A delivered order is late when its delivery date is after the estimated date. | `is_late` |
| R5 | Payment reconciliation | Reject | Sum of payments must match item price plus freight, within the greater of R$0.01 or 1%. Orders with no payment rows fail. | `payment_reconciliation_failed` |
| R6 | Item validity | Reject (item level) | Price must be above zero, freight must not be negative, and the seller and product must exist. | `invalid_price`, `invalid_freight`, `unknown_seller`, `unknown_product` |
| R7 | Category normalization | Normalize | Map the Portuguese category to English. Missing categories become `uncategorized`. | `category_en`, `category_untranslated` |
| R8 | Customer identity | Reject and key | `customer_unique_id` identifies the person. Rows without it are rejected. | `missing_customer_unique_id` |
| R9 | Latest valid review | Reject and dedupe | Keep the latest valid review per order. Scores must be 1 to 5. | `invalid_score`, `superseded_by_newer_review` |
| R10 | Geolocation | Reject and aggregate | Coordinates must fall inside Brazil's bounds. Keep one centroid per 5-digit zip prefix. | `outside_brazil_bounds`, `invalid_coordinates` |

## Cascade rules

- An order item, payment or review whose order was quarantined gets the reason `order_quarantined`.
- An order whose customer was quarantined gets the reason `unknown_customer`.
- Reason codes are comma-separated when several apply to one row.

## Why these thresholds

- **180 days:** Delivery times in Olist are mostly well under this. Longer ones are kept but flagged, so they don't skew averages silently.
- **Payment tolerance:** R$0.01 covers rounding. The 1% margin covers small differences between the payment and the price. Check the actual mismatch distribution after the first run, and tighten or loosen the margin if the data calls for it.
