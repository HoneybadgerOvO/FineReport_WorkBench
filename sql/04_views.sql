-- ============================================================
-- 04_views.sql
-- 创建商业报表系统常用业务视图（7个核心视图）
-- ============================================================

SET NAMES utf8mb4;
USE biz_report;

-- ------------------------------------------------------------
-- 1. v_order_detail：销售订单明细宽表（含门店、大区、商品、一二级品类、客户）
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_order_detail AS
SELECT
    oi.item_id,
    o.order_id,
    o.order_no,
    o.order_date,
    o.order_time,
    DATE_FORMAT(o.order_date, '%Y-%m') AS ym,
    o.channel,
    o.payment_method,
    o.status AS order_status,
    s.store_id,
    s.store_code,
    s.store_name,
    s.store_type,
    s.city,
    r.region_id,
    r.region_name,
    o.emp_id,
    e.emp_name,
    o.customer_id,
    c.customer_name,
    c.member_level,
    oi.line_no,
    p.product_id,
    p.sku,
    p.product_name,
    p.brand,
    c2.category_id,
    c2.category_name,
    c1.category_id   AS top_category_id,
    c1.category_name AS top_category_name,
    oi.quantity,
    oi.unit_price,
    oi.discount_rate,
    oi.sale_price,
    oi.line_amount,
    oi.cost_amount,
    oi.gross_profit
FROM fact_sales_order_item oi
JOIN fact_sales_order o   ON oi.order_id = o.order_id
JOIN dim_store s          ON o.store_id = s.store_id
JOIN dim_region r         ON s.region_id = r.region_id
JOIN dim_employee e       ON o.emp_id = e.emp_id
JOIN dim_product p        ON oi.product_id = p.product_id
JOIN dim_category c2      ON p.category_id = c2.category_id
JOIN dim_category c1      ON c2.parent_id = c1.category_id
LEFT JOIN dim_customer c  ON o.customer_id = c.customer_id;

-- ------------------------------------------------------------
-- 2. v_daily_store_sales：门店每日销售汇总（仅统计已完成订单）
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_daily_store_sales AS
SELECT
    o.order_date,
    DATE_FORMAT(o.order_date, '%Y-%m') AS ym,
    r.region_name,
    s.store_id,
    s.store_code,
    s.store_name,
    s.store_type,
    COUNT(DISTINCT o.order_id) AS order_cnt,
    SUM(o.total_qty)           AS total_qty,
    SUM(o.gross_amount)        AS gross_sales,
    SUM(o.discount_amount)     AS discount_sales,
    SUM(o.net_amount)          AS net_sales,
    ROUND(SUM(o.net_amount) / COUNT(DISTINCT o.order_id), 2) AS avg_order_value
FROM fact_sales_order o
JOIN dim_store s  ON o.store_id = s.store_id
JOIN dim_region r ON s.region_id = r.region_id
WHERE o.status = '已完成'
GROUP BY
    o.order_date,
    DATE_FORMAT(o.order_date, '%Y-%m'),
    r.region_name,
    s.store_id,
    s.store_code,
    s.store_name,
    s.store_type;

-- ------------------------------------------------------------
-- 3. v_monthly_store_kpi：门店月度核心 KPI（含毛利、目标与达成率）
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_monthly_store_kpi AS
SELECT
    m.ym,
    r.region_name,
    s.store_id,
    s.store_code,
    s.store_name,
    s.store_type,
    m.order_cnt,
    m.customer_cnt,
    m.total_qty,
    m.net_sales,
    m.total_cost,
    m.gross_profit,
    ROUND(m.gross_profit / NULLIF(m.net_sales, 0) * 100, 2) AS gross_margin_pct,
    ROUND(m.net_sales / NULLIF(m.order_cnt, 0), 2)        AS avg_order_value,
    t.target_amount,
    ROUND(m.net_sales / NULLIF(t.target_amount, 0) * 100, 2) AS target_achieve_pct
FROM (
    SELECT
        DATE_FORMAT(o.order_date, '%Y-%m') AS ym,
        o.store_id,
        COUNT(DISTINCT o.order_id) AS order_cnt,
        COUNT(DISTINCT o.customer_id) AS customer_cnt,
        SUM(oi.quantity) AS total_qty,
        SUM(oi.line_amount) AS net_sales,
        SUM(oi.cost_amount) AS total_cost,
        SUM(oi.gross_profit) AS gross_profit
    FROM fact_sales_order o
    JOIN fact_sales_order_item oi ON o.order_id = oi.order_id
    WHERE o.status = '已完成'
    GROUP BY DATE_FORMAT(o.order_date, '%Y-%m'), o.store_id
) m
JOIN dim_store s  ON m.store_id = s.store_id
JOIN dim_region r ON s.region_id = r.region_id
LEFT JOIN fact_sales_target t ON m.store_id = t.store_id AND m.ym = t.ym;

-- ------------------------------------------------------------
-- 4. v_product_sales_rank：商品全周期销售与毛利排行视图
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_product_sales_rank AS
SELECT
    p.product_id,
    p.sku,
    p.product_name,
    p.brand,
    c1.category_name AS top_category_name,
    c2.category_name AS category_name,
    COALESCE(agg.total_qty, 0)    AS total_qty,
    COALESCE(agg.total_sales, 0)  AS total_sales,
    COALESCE(agg.total_profit, 0) AS total_profit,
    ROUND(
        COALESCE(agg.total_profit, 0) / NULLIF(COALESCE(agg.total_sales, 0), 0) * 100,
        2
    ) AS gross_margin_pct,
    DENSE_RANK() OVER (ORDER BY COALESCE(agg.total_sales, 0) DESC) AS sales_rank
FROM dim_product p
JOIN dim_category c2 ON p.category_id = c2.category_id
JOIN dim_category c1 ON c2.parent_id = c1.category_id
LEFT JOIN (
    SELECT
        oi.product_id,
        SUM(oi.quantity)     AS total_qty,
        SUM(oi.line_amount)  AS total_sales,
        SUM(oi.gross_profit) AS total_profit
    FROM fact_sales_order_item oi
    JOIN fact_sales_order o ON oi.order_id = o.order_id
    WHERE o.status = '已完成'
    GROUP BY oi.product_id
) agg ON p.product_id = agg.product_id;

-- ------------------------------------------------------------
-- 5. v_customer_rfm：会员 RFM 基础指标视图（基准日期 2025-12-31）
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_customer_rfm AS
SELECT
    c.customer_id,
    c.customer_name,
    c.member_level,
    c.city,
    c.register_date,
    MAX(o.order_date) AS last_order_date,
    DATEDIFF('2025-12-31', MAX(o.order_date)) AS recency_days,
    COUNT(o.order_id) AS frequency_cnt,
    COALESCE(SUM(o.net_amount), 0.00) AS monetary_amount
FROM dim_customer c
LEFT JOIN fact_sales_order o
  ON c.customer_id = o.customer_id AND o.status = '已完成'
GROUP BY
    c.customer_id, c.customer_name, c.member_level, c.city, c.register_date;

-- ------------------------------------------------------------
-- 6. v_inventory_alert：低库存预警视图（在手库存 < 安全库存）
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_inventory_alert AS
SELECT
    r.region_name,
    s.store_id,
    s.store_code,
    s.store_name,
    p.product_id,
    p.sku,
    p.product_name,
    sup.supplier_name,
    inv.on_hand_qty,
    inv.safety_stock,
    (inv.safety_stock - inv.on_hand_qty) AS shortage_qty,
    inv.updated_at
FROM fact_inventory inv
JOIN dim_store s       ON inv.store_id = s.store_id
JOIN dim_region r      ON s.region_id = r.region_id
JOIN dim_product p     ON inv.product_id = p.product_id
JOIN dim_supplier sup  ON p.supplier_id = sup.supplier_id
WHERE inv.on_hand_qty < inv.safety_stock
  AND s.status = 1
  AND p.is_active = 1;

-- ------------------------------------------------------------
-- 7. v_monthly_store_pnl：门店月度损益（P&L）视图（收入 - 成本 - 费用）
-- ------------------------------------------------------------
CREATE OR REPLACE VIEW v_monthly_store_pnl AS
SELECT
    rev.ym,
    r.region_name,
    s.store_id,
    s.store_code,
    s.store_name,
    rev.net_sales,
    rev.cost_amount,
    rev.gross_profit,
    COALESCE(exp_agg.total_expense, 0.00) AS store_expense,
    (rev.gross_profit - COALESCE(exp_agg.total_expense, 0.00)) AS operating_profit,
    ROUND(
        (rev.gross_profit - COALESCE(exp_agg.total_expense, 0.00)) / NULLIF(rev.net_sales, 0) * 100,
        2
    ) AS operating_margin_pct
FROM (
    SELECT
        DATE_FORMAT(o.order_date, '%Y-%m') AS ym,
        o.store_id,
        SUM(oi.line_amount)  AS net_sales,
        SUM(oi.cost_amount)  AS cost_amount,
        SUM(oi.gross_profit) AS gross_profit
    FROM fact_sales_order o
    JOIN fact_sales_order_item oi ON o.order_id = oi.order_id
    WHERE o.status = '已完成'
    GROUP BY DATE_FORMAT(o.order_date, '%Y-%m'), o.store_id
) rev
JOIN dim_store s  ON rev.store_id = s.store_id
JOIN dim_region r ON s.region_id = r.region_id
LEFT JOIN (
    SELECT
        DATE_FORMAT(expense_date, '%Y-%m') AS ym,
        store_id,
        SUM(amount) AS total_expense
    FROM fact_expense
    WHERE store_id IS NOT NULL
    GROUP BY DATE_FORMAT(expense_date, '%Y-%m'), store_id
) exp_agg ON rev.ym = exp_agg.ym AND rev.store_id = exp_agg.store_id;
