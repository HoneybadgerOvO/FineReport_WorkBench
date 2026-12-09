-- ============================================================
-- 05_routines.sql
-- 创建存储函数、存储过程、触发器与定时事件示例
-- 说明：触发器放在数据生成脚本之后创建，避免大批量导数时额外触发审计逻辑
-- ============================================================

SET NAMES utf8mb4;
USE biz_report;

-- 清理旧对象（可重复执行）
DROP TRIGGER IF EXISTS trg_item_before_insert;
DROP TRIGGER IF EXISTS trg_return_after_insert;
DROP TRIGGER IF EXISTS trg_product_price_audit;
DROP PROCEDURE IF EXISTS sp_create_order_demo;
DROP PROCEDURE IF EXISTS sp_store_ranking;
DROP PROCEDURE IF EXISTS sp_monthly_report;
DROP FUNCTION IF EXISTS fn_growth_rate;
DROP FUNCTION IF EXISTS fn_member_discount;

DELIMITER $$

-- ------------------------------------------------------------
-- 1. 存储函数 fn_member_discount：根据会员等级返回默认折扣率
-- ------------------------------------------------------------
CREATE FUNCTION fn_member_discount(p_level VARCHAR(10))
RETURNS DECIMAL(4,3)
DETERMINISTIC
BEGIN
    DECLARE v_rate DECIMAL(4,3);
    CASE p_level
        WHEN '钻石' THEN SET v_rate = 0.850;
        WHEN '金卡' THEN SET v_rate = 0.900;
        WHEN '银卡' THEN SET v_rate = 0.950;
        ELSE SET v_rate = 1.000;
    END CASE;
    RETURN v_rate;
END$$

-- ------------------------------------------------------------
-- 2. 存储函数 fn_growth_rate：计算增长率（百分比），安全处理分母为 0
-- ------------------------------------------------------------
CREATE FUNCTION fn_growth_rate(p_cur DECIMAL(16,2), p_prev DECIMAL(16,2))
RETURNS DECIMAL(8,2)
DETERMINISTIC
BEGIN
    IF p_prev IS NULL OR p_prev = 0 THEN
        RETURN NULL;
    END IF;
    RETURN ROUND((p_cur - p_prev) / p_prev * 100, 2);
END$$

-- ------------------------------------------------------------
-- 3. 存储过程 sp_monthly_report：输出指定年月的门店经营月报
-- ------------------------------------------------------------
CREATE PROCEDURE sp_monthly_report(IN p_ym CHAR(7))
BEGIN
    -- 返回该月各门店 KPI 及与上月对比的环比增长率
    SELECT
        cur.ym,
        cur.region_name,
        cur.store_code,
        cur.store_name,
        cur.order_cnt,
        cur.net_sales,
        cur.gross_profit,
        cur.gross_margin_pct,
        cur.target_amount,
        cur.target_achieve_pct,
        prev.net_sales AS prev_month_sales,
        fn_growth_rate(cur.net_sales, prev.net_sales) AS mom_growth_pct
    FROM v_monthly_store_kpi cur
    LEFT JOIN v_monthly_store_kpi prev
      ON cur.store_id = prev.store_id
     AND prev.ym = DATE_FORMAT(
            DATE_SUB(STR_TO_DATE(CONCAT(p_ym, '-01'), '%Y-%m-%d'), INTERVAL 1 MONTH),
            '%Y-%m'
         )
    WHERE cur.ym = p_ym
    ORDER BY cur.net_sales DESC;
END$$

-- ------------------------------------------------------------
-- 4. 存储过程 sp_store_ranking：按年月统计门店排名（含游标演示）
-- ------------------------------------------------------------
CREATE PROCEDURE sp_store_ranking(IN p_year INT, IN p_month INT)
BEGIN
    DECLARE v_ym CHAR(7);
    DECLARE v_done TINYINT DEFAULT 0;
    DECLARE v_store_name VARCHAR(50);
    DECLARE v_sales DECIMAL(14,2);
    DECLARE v_rank INT DEFAULT 0;

    DECLARE cur_top CURSOR FOR
        SELECT s.store_name, COALESCE(SUM(o.net_amount), 0.00) AS sales
        FROM dim_store s
        LEFT JOIN fact_sales_order o
          ON s.store_id = o.store_id
         AND o.status = '已完成'
         AND DATE_FORMAT(o.order_date, '%Y-%m') = v_ym
        WHERE s.status = 1
        GROUP BY s.store_id, s.store_name
        ORDER BY sales DESC
        LIMIT 5;

    DECLARE CONTINUE HANDLER FOR NOT FOUND SET v_done = 1;

    SET v_ym = CONCAT(p_year, '-', LPAD(p_month, 2, '0'));

    DROP TEMPORARY TABLE IF EXISTS tmp_top5_ranking;
    CREATE TEMPORARY TABLE tmp_top5_ranking (
        rank_no    INT           NOT NULL,
        ym         CHAR(7)       NOT NULL,
        store_name VARCHAR(50)   NOT NULL,
        net_sales  DECIMAL(14,2) NOT NULL
    );

    OPEN cur_top;
    read_loop: LOOP
        FETCH cur_top INTO v_store_name, v_sales;
        IF v_done = 1 THEN
            LEAVE read_loop;
        END IF;
        SET v_rank = v_rank + 1;
        INSERT INTO tmp_top5_ranking (rank_no, ym, store_name, net_sales)
        VALUES (v_rank, v_ym, v_store_name, v_sales);
    END LOOP;
    CLOSE cur_top;

    SELECT * FROM tmp_top5_ranking ORDER BY rank_no;
    DROP TEMPORARY TABLE IF EXISTS tmp_top5_ranking;
END$$

-- ------------------------------------------------------------
-- 5. 存储过程 sp_create_order_demo：事务创建单品订单并扣减库存（含异常回滚）
-- ------------------------------------------------------------
CREATE PROCEDURE sp_create_order_demo(
    IN  p_store_id       SMALLINT,
    IN  p_customer_id    INT,
    IN  p_emp_id         INT,
    IN  p_product_id     INT,
    IN  p_qty            INT,
    IN  p_channel        VARCHAR(10),
    IN  p_payment_method VARCHAR(10),
    OUT p_new_order_id   BIGINT
)
BEGIN
    DECLARE v_list_price    DECIMAL(10,2);
    DECLARE v_cost_price    DECIMAL(10,2);
    DECLARE v_member_level  VARCHAR(10);
    DECLARE v_discount_rate DECIMAL(4,3);
    DECLARE v_sale_price    DECIMAL(10,2);
    DECLARE v_line_amount   DECIMAL(12,2);
    DECLARE v_gross_amount  DECIMAL(12,2);
    DECLARE v_cost_amount   DECIMAL(12,2);
    DECLARE v_on_hand       INT;
    DECLARE v_order_no      VARCHAR(24);

    DECLARE EXIT HANDLER FOR SQLEXCEPTION
    BEGIN
        ROLLBACK;
        RESIGNAL;
    END;

    IF p_qty <= 0 THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '购买数量必须大于 0';
    END IF;

    START TRANSACTION;

    -- 锁定库存记录防止超卖
    SELECT on_hand_qty INTO v_on_hand
    FROM fact_inventory
    WHERE store_id = p_store_id AND product_id = p_product_id
    FOR UPDATE;

    IF v_on_hand IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '该门店无此商品库存记录';
    END IF;

    IF v_on_hand < p_qty THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = '库存不足，无法下单';
    END IF;

    SELECT list_price, cost_price INTO v_list_price, v_cost_price
    FROM dim_product
    WHERE product_id = p_product_id;

    IF p_customer_id IS NOT NULL THEN
        SELECT member_level INTO v_member_level
        FROM dim_customer
        WHERE customer_id = p_customer_id;
        SET v_discount_rate = fn_member_discount(v_member_level);
    ELSE
        SET v_discount_rate = 1.000;
    END IF;

    SET v_sale_price   = ROUND(v_list_price * v_discount_rate, 2);
    SET v_gross_amount = ROUND(v_list_price * p_qty, 2);
    SET v_line_amount  = ROUND(v_sale_price * p_qty, 2);
    SET v_cost_amount  = ROUND(v_cost_price * p_qty, 2);
    SET v_order_no     = CONCAT('DEMO', DATE_FORMAT(NOW(), '%Y%m%d%H%i%s'), LPAD(CONNECTION_ID() % 1000, 3, '0'));

    INSERT INTO fact_sales_order (
        order_no, order_date, order_time, store_id, customer_id, emp_id,
        channel, payment_method, status, total_qty, gross_amount, discount_amount, net_amount
    ) VALUES (
        v_order_no, CURDATE(), NOW(), p_store_id, p_customer_id, p_emp_id,
        p_channel, p_payment_method, '已完成', p_qty, v_gross_amount,
        ROUND(v_gross_amount - v_line_amount, 2), v_line_amount
    );

    SET p_new_order_id = LAST_INSERT_ID();

    INSERT INTO fact_sales_order_item (
        order_id, line_no, product_id, quantity, unit_price, discount_rate,
        sale_price, line_amount, cost_amount
    ) VALUES (
        p_new_order_id, 1, p_product_id, p_qty, v_list_price, v_discount_rate,
        v_sale_price, v_line_amount, v_cost_amount
    );

    UPDATE fact_inventory
    SET on_hand_qty = on_hand_qty - p_qty,
        updated_at  = NOW()
    WHERE store_id = p_store_id AND product_id = p_product_id;

    COMMIT;
END$$

-- ------------------------------------------------------------
-- 6. 触发器 trg_product_price_audit：商品调价后自动写审计日志
-- ------------------------------------------------------------
CREATE TRIGGER trg_product_price_audit
AFTER UPDATE ON dim_product
FOR EACH ROW
BEGIN
    IF OLD.list_price <> NEW.list_price OR OLD.cost_price <> NEW.cost_price THEN
        INSERT INTO sys_audit_log (table_name, action, record_id, old_value, new_value, changed_by)
        VALUES (
            'dim_product',
            'UPDATE',
            NEW.product_id,
            JSON_OBJECT('cost_price', OLD.cost_price, 'list_price', OLD.list_price),
            JSON_OBJECT('cost_price', NEW.cost_price, 'list_price', NEW.list_price),
            CURRENT_USER()
        );
    END IF;
END$$

-- ------------------------------------------------------------
-- 7. 触发器 trg_return_after_insert：新增退货单后同步订单状态为“已退货”
-- ------------------------------------------------------------
CREATE TRIGGER trg_return_after_insert
AFTER INSERT ON fact_sales_return
FOR EACH ROW
BEGIN
    UPDATE fact_sales_order
    SET status = '已退货'
    WHERE order_id = NEW.order_id;
END$$

-- ------------------------------------------------------------
-- 8. 触发器 trg_item_before_insert：插入明细前自动校准成交单价与行金额
-- ------------------------------------------------------------
CREATE TRIGGER trg_item_before_insert
BEFORE INSERT ON fact_sales_order_item
FOR EACH ROW
BEGIN
    SET NEW.sale_price  = ROUND(NEW.unit_price * NEW.discount_rate, 2);
    SET NEW.line_amount = ROUND(NEW.sale_price * NEW.quantity, 2);
END$$

DELIMITER ;

-- ------------------------------------------------------------
-- 9. 定时事件 EVENT 示例（默认注释，需要时开启 event_scheduler=ON 后执行）
-- ------------------------------------------------------------
/*
SET GLOBAL event_scheduler = ON;

DROP EVENT IF EXISTS ev_daily_inventory_snapshot;
DELIMITER $$
CREATE EVENT ev_daily_inventory_snapshot
ON SCHEDULE EVERY 1 DAY
STARTS TIMESTAMP(CURRENT_DATE, '23:55:00')
DO
BEGIN
    INSERT INTO sys_audit_log (table_name, action, record_id, old_value, new_value, changed_by)
    SELECT
        'fact_inventory',
        'INSERT',
        0,
        NULL,
        JSON_OBJECT('alert_count', COUNT(*), 'check_date', CURDATE()),
        'event_scheduler'
    FROM v_inventory_alert;
END$$
DELIMITER ;
*/
