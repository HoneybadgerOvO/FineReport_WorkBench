-- ============================================================
-- 06_verify.sql
-- biz_report 数据量与业务一致性校验脚本
-- 说明：每条校验 SQL 的注释中均标明了预期结果，用于验证脚本执行是否成功
-- ============================================================

SET NAMES utf8mb4;
USE biz_report;

-- ------------------------------------------------------------
-- 1. 各表行数检查
-- 预期：
--   dim_region=5, dim_store=30, dim_department=8, dim_employee=210,
--   dim_category=30, dim_supplier=20, dim_product=300, dim_customer=5000,
--   dim_date=1461, fact_sales_order ~35,000, fact_sales_order_item 90,000~120,000
-- ------------------------------------------------------------
SELECT 'dim_region'               AS table_name, COUNT(*) AS row_cnt FROM dim_region
UNION ALL SELECT 'dim_store',                COUNT(*) FROM dim_store
UNION ALL SELECT 'dim_department',           COUNT(*) FROM dim_department
UNION ALL SELECT 'dim_employee',             COUNT(*) FROM dim_employee
UNION ALL SELECT 'dim_category',             COUNT(*) FROM dim_category
UNION ALL SELECT 'dim_supplier',             COUNT(*) FROM dim_supplier
UNION ALL SELECT 'dim_product',              COUNT(*) FROM dim_product
UNION ALL SELECT 'dim_customer',             COUNT(*) FROM dim_customer
UNION ALL SELECT 'dim_date',                 COUNT(*) FROM dim_date
UNION ALL SELECT 'fact_sales_order',         COUNT(*) FROM fact_sales_order
UNION ALL SELECT 'fact_sales_order_item',    COUNT(*) FROM fact_sales_order_item
UNION ALL SELECT 'fact_sales_return',        COUNT(*) FROM fact_sales_return
UNION ALL SELECT 'fact_purchase_order',      COUNT(*) FROM fact_purchase_order
UNION ALL SELECT 'fact_purchase_order_item', COUNT(*) FROM fact_purchase_order_item
UNION ALL SELECT 'fact_inventory',           COUNT(*) FROM fact_inventory
UNION ALL SELECT 'fact_sales_target',        COUNT(*) FROM fact_sales_target
UNION ALL SELECT 'fact_expense',             COUNT(*) FROM fact_expense;

-- ------------------------------------------------------------
-- 2. 订单主表金额与明细表汇总金额一致性校验
-- 预期结果：返回 0 行
-- ------------------------------------------------------------
SELECT o.order_id, o.order_no, o.net_amount, t.sum_net
FROM fact_sales_order o
JOIN (
    SELECT order_id, SUM(line_amount) AS sum_net
    FROM fact_sales_order_item
    GROUP BY order_id
) t ON o.order_id = t.order_id
WHERE ABS(o.net_amount - t.sum_net) > 0.01;

-- ------------------------------------------------------------
-- 3. 校验不存在早于门店开业日期的订单
-- 预期结果：返回 0 行
-- ------------------------------------------------------------
SELECT o.order_id, o.order_no, o.order_date, s.store_code, s.open_date
FROM fact_sales_order o
JOIN dim_store s ON o.store_id = s.store_id
WHERE o.order_date < s.open_date;

-- ------------------------------------------------------------
-- 4. 校验已关闭门店 S027 在 2025-10-01 及之后没有订单
-- 预期结果：返回 0 行
-- ------------------------------------------------------------
SELECT o.order_id, o.order_no, o.order_date
FROM fact_sales_order o
JOIN dim_store s ON o.store_id = s.store_id
WHERE s.store_code = 'S027'
  AND o.order_date >= '2025-10-01';

-- ------------------------------------------------------------
-- 5. 校验不存在下单早于会员注册日期的订单
-- 预期结果：返回 0 行
-- ------------------------------------------------------------
SELECT o.order_id, o.order_no, o.order_date, c.customer_id, c.register_date
FROM fact_sales_order o
JOIN dim_customer c ON o.customer_id = c.customer_id
WHERE o.order_date < c.register_date;

-- ------------------------------------------------------------
-- 6. 校验订单导购员工是否归属于下单门店
-- 预期结果：返回 0 行
-- ------------------------------------------------------------
SELECT o.order_id, o.store_id AS order_store, e.emp_id, e.store_id AS emp_store
FROM fact_sales_order o
JOIN dim_employee e ON o.emp_id = e.emp_id
WHERE o.store_id <> e.store_id;

-- ------------------------------------------------------------
-- 7. 校验退货表与订单状态“已退货”是否严格 1:1 对应
-- 预期结果：返回 0 行
-- ------------------------------------------------------------
SELECT o.order_id, o.status, r.return_id
FROM fact_sales_order o
LEFT JOIN fact_sales_return r ON o.order_id = r.order_id
WHERE (o.status = '已退货' AND r.return_id IS NULL)
   OR (o.status <> '已退货' AND r.return_id IS NOT NULL);

-- ------------------------------------------------------------
-- 8. 校验订单明细总行数是否在 90,000 ~ 120,000 区间
-- 预期结果：status_flag = 'PASS'
-- ------------------------------------------------------------
SELECT
    COUNT(*) AS item_count,
    CASE WHEN COUNT(*) BETWEEN 90000 AND 120000 THEN 'PASS' ELSE 'FAIL' END AS status_flag
FROM fact_sales_order_item;

-- ------------------------------------------------------------
-- 9. 校验 2024 vs 2025 年销售额同比是否呈正增长
-- 预期结果：2025年营收 > 2024年营收（增长约 20%~25%）
-- ------------------------------------------------------------
SELECT
    YEAR(order_date) AS sales_year,
    COUNT(*) AS completed_orders,
    SUM(net_amount) AS total_revenue
FROM fact_sales_order
WHERE status = '已完成'
GROUP BY YEAR(order_date)
ORDER BY sales_year;

-- ------------------------------------------------------------
-- 10. 校验视图与存储函数可用性
-- 预期结果：正常返回数据无报错
-- ------------------------------------------------------------
SELECT fn_member_discount('金卡') AS gold_discount,
       fn_growth_rate(120.00, 100.00) AS growth_pct,
       fn_growth_rate(100.00, 0.00) AS zero_base_safe;

SELECT COUNT(*) AS view_order_detail_cnt FROM v_order_detail;
SELECT COUNT(*) AS view_inventory_alert_cnt FROM v_inventory_alert;
