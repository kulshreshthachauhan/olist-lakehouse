"""Known-answer tests for the silver and gold business rules.

Expected values were worked out by hand from tests/fixtures. If you change a fixture,
change the expectations here too.
"""

import pytest

from local_runner import build_warehouse


@pytest.fixture(scope="module")
def con():
    return build_warehouse()


def ids(con, sql):
    return {row[0] for row in con.execute(sql).fetchall()}


def count(con, sql):
    return con.execute(sql).fetchone()[0]


def test_order_quarantine_reasons(con):
    rows = dict(con.execute("SELECT order_id, reject_reason FROM quarantine_orders").fetchall())
    expected = {
        "O5": "delivered_without_delivery_date",  # R2
        "O6": "negative_delivery_duration",       # R3
        "O7": "unknown_status",                   # R2
        "O10": "missing_purchase_timestamp",      # R2 (also unknown_customer, because C9 was rejected)
        "O11": "payment_reconciliation_failed",   # R5: 98 paid against 100 owed, 2% off
        "O12": "payment_reconciliation_failed",   # R5: no payment rows
    }
    assert set(rows) == set(expected)
    for order_id, reason in expected.items():
        assert reason in rows[order_id], (order_id, rows[order_id])


def test_clean_orders(con):
    assert ids(con, "SELECT order_id FROM silver_orders") == {
        "O1", "O2", "O3", "O4", "O8", "O9", "O13", "O14", "O15", "O16", "O17", "O18",
    }


def test_revenue_and_delivery_flags(con):
    assert ids(con, "SELECT order_id FROM silver_orders WHERE NOT is_revenue_eligible") == {"O3", "O4"}  # R1
    assert ids(con, "SELECT order_id FROM silver_orders WHERE is_late") == {"O2", "O8"}                 # R4
    assert ids(con, "SELECT order_id FROM silver_orders WHERE is_delivery_outlier") == {"O8"}           # R3


def test_payment_tolerance_boundary(con):
    # O14: 99.60 paid against 100.00 owed is inside tolerance, so it is kept.
    # O11: 98.00 against 100.00 is outside tolerance, so it is rejected (checked above).
    kept = ids(con, "SELECT order_id FROM silver_orders")
    assert "O14" in kept
    assert "O11" not in kept


def test_item_rules_and_cascade(con):
    assert count(con, "SELECT count(*) FROM silver_order_items") == 10
    item_reasons = sorted(con.execute(
        "SELECT order_id, reject_reason FROM quarantine_order_items WHERE reject_reason <> 'order_quarantined'"
    ).fetchall())
    assert item_reasons == [
        ("O15", "invalid_price"),     # R6
        ("O16", "unknown_seller"),    # R6
        ("O17", "unknown_product"),   # R6
    ]
    assert count(
        con, "SELECT count(*) FROM quarantine_order_items WHERE reject_reason = 'order_quarantined'"
    ) == 6


def test_payments_follow_their_orders(con):
    assert count(con, "SELECT count(*) FROM silver_order_payments") == 13
    assert count(con, "SELECT count(*) FROM quarantine_order_payments") == 5


def test_review_latest_valid_wins(con):
    assert ids(con, "SELECT review_id FROM silver_reviews") == {"R1", "R3", "R4", "R6"}  # R9
    reasons = dict(con.execute("SELECT review_id, reject_reason FROM quarantine_reviews").fetchall())
    assert reasons["R2"] == "superseded_by_newer_review"  # older valid review for O2
    assert reasons["R7"] == "superseded_by_newer_review"  # older valid review for O18
    assert "invalid_score" in reasons["R5"]               # score 7
    assert "invalid_score" in reasons["R8"]               # empty score


def test_customer_identity_and_repeat_buyers(con):
    assert ids(con, "SELECT customer_id FROM quarantine_customers") == {"C9"}  # R8
    assert con.execute(
        "SELECT eligible_orders, is_repeat_buyer FROM dim_customer WHERE customer_unique_id = 'U1'"
    ).fetchone() == (3, True)  # C1 and C16 map to U1; O1, O13 and O18 count as eligible
    assert count(con, "SELECT count(*) FROM dim_customer") == 14


def test_geolocation_padding_bounds_and_centroids(con):
    # Four points for zip 01001: three padded already, plus '1001' padded to '01001'.
    assert count(con, "SELECT n_points FROM silver_geolocation WHERE zip_prefix = '01001'") == 4
    assert ids(con, "SELECT zip_prefix FROM quarantine_geolocation") == {"99999", "99998"}  # R10


def test_categories_and_gmv(con):
    assert con.execute("SELECT round(sum(gmv), 2) FROM agg_daily_gmv").fetchone()[0] == 511.0
    by_category = dict(con.execute(
        "SELECT category_en, round(sum(gmv), 2) FROM agg_category_monthly GROUP BY category_en"
    ).fetchall())
    assert by_category == {
        "perfumery": 126.0,
        "bed_bath_table": 265.0,
        "categoria_nova": 20.0,     # no translation, so the original name is kept
        "uncategorized": 100.0,     # empty category name
    }
    assert con.execute(
        "SELECT category_untranslated FROM dim_product WHERE product_id = 'P4'"
    ).fetchone()[0] is True  # R7


def test_canceled_orders_never_count_as_revenue(con):
    assert count(
        con, "SELECT count(*) FROM fact_order_items WHERE order_status = 'canceled' AND is_revenue_eligible"
    ) == 0


def test_all_quality_checks_pass(con):
    rows = con.execute("SELECT check_name, failing_rows, status FROM dq_results").fetchall()
    assert rows, "no checks ran"
    failed = [row for row in rows if row[2] != "PASS"]
    assert not failed, failed
