-- ============================================================
-- 03_generate_data.sql
-- 纯 SQL 确定性批量生成业务测试数据（订单明细约 10.5 万行）
-- 特点：基于 CRC32 确定性哈希生成，可重复执行，无外部依赖
-- ============================================================

SET NAMES utf8mb4;
USE biz_report;

SET SQL_SAFE_UPDATES = 0;

-- ------------------------------------------------------------
-- 0. 清理历史生成数据（保留 02_base_data.sql 的 5 张基础维度表）
-- ------------------------------------------------------------
SET FOREIGN_KEY_CHECKS = 0;
TRUNCATE TABLE sys_audit_log;
TRUNCATE TABLE fact_expense;
TRUNCATE TABLE fact_sales_target;
TRUNCATE TABLE fact_inventory;
TRUNCATE TABLE fact_purchase_order_item;
TRUNCATE TABLE fact_purchase_order;
TRUNCATE TABLE fact_sales_return;
TRUNCATE TABLE fact_sales_order_item;
TRUNCATE TABLE fact_sales_order;
TRUNCATE TABLE dim_customer;
TRUNCATE TABLE dim_product;
TRUNCATE TABLE dim_employee;
TRUNCATE TABLE dim_date;
TRUNCATE TABLE util_seq;
TRUNCATE TABLE util_digit;
SET FOREIGN_KEY_CHECKS = 1;

-- ------------------------------------------------------------
-- 1. 工具表 util_digit（0-9）与 util_seq（1-100000）
-- ------------------------------------------------------------
INSERT INTO util_digit (d) VALUES (0),(1),(2),(3),(4),(5),(6),(7),(8),(9);

INSERT INTO util_seq (n)
SELECT d1.d + d2.d * 10 + d3.d * 100 + d4.d * 1000 + d5.d * 10000 + 1 AS n
FROM util_digit d1
CROSS JOIN util_digit d2
CROSS JOIN util_digit d3
CROSS JOIN util_digit d4
CROSS JOIN util_digit d5;

-- ------------------------------------------------------------
-- 2. 日期维度 dim_date（2023-01-01 至 2026-12-31，共 1461 天）
--    说明：is_holiday 采用简化固定规则（元旦1/1、五一5/1-5/5、国庆10/1-10/7）
-- ------------------------------------------------------------
INSERT INTO dim_date (
    date_key, full_date, cal_year, cal_quarter, cal_month, cal_day,
    week_of_year, day_of_week, is_weekend, is_holiday, ym
)
SELECT
    CAST(DATE_FORMAT(d, '%Y%m%d') AS UNSIGNED) AS date_key,
    d AS full_date,
    YEAR(d) AS cal_year,
    QUARTER(d) AS cal_quarter,
    MONTH(d) AS cal_month,
    DAY(d) AS cal_day,
    WEEK(d, 3) AS week_of_year,
    WEEKDAY(d) + 1 AS day_of_week,
    CASE WHEN WEEKDAY(d) >= 5 THEN 1 ELSE 0 END AS is_weekend,
    CASE
        WHEN (MONTH(d) = 1 AND DAY(d) = 1)
          OR (MONTH(d) = 5 AND DAY(d) BETWEEN 1 AND 5)
          OR (MONTH(d) = 10 AND DAY(d) BETWEEN 1 AND 7)
        THEN 1 ELSE 0
    END AS is_holiday,
    DATE_FORMAT(d, '%Y-%m') AS ym
FROM (
    SELECT DATE_ADD('2023-01-01', INTERVAL (n - 1) DAY) AS d
    FROM util_seq
    WHERE n <= 1461
) t;

-- ------------------------------------------------------------
-- 3. 员工维度 dim_employee（210人：30店×6人=180门店员工 + 30总部员工）
--    门店员工：emp_id 1..180，门店 s 的员工为 (s-1)*6 + 1..6，其中第1名为店长
--    总部员工：emp_id 181..210，其中 181 为总经理，182..187 为各部门总监
-- ------------------------------------------------------------
-- 先插入总部高层（181 总经理，182-187 部门总监）和门店店长、店员占位，
-- 为满足自引用外键 manager_id，分批次插入：先插无上级或上级已存在的层级
INSERT INTO dim_employee (
    emp_id, emp_no, emp_name, gender, dept_id, store_id, position, manager_id, hire_date, salary, status
)
VALUES
(181, 'E00181', '陈志远', '男', 1, NULL, '总经理',       NULL, '2015-03-01', 45000.00, 1),
(182, 'E00182', '林静怡', '女', 2, NULL, '销售总监',     181,  '2016-04-12', 28000.00, 1),
(183, 'E00183', '周建国', '男', 3, NULL, '采购总监',     181,  '2016-06-01', 27000.00, 1),
(184, 'E00184', '吴晓梅', '女', 4, NULL, '财务总监',     181,  '2015-09-15', 29000.00, 1),
(185, 'E00185', '郑海燕', '女', 5, NULL, '人力总监',     181,  '2017-02-20', 25000.00, 1),
(186, 'E00186', '徐明哲', '男', 6, NULL, '技术总监',     181,  '2017-08-08', 32000.00, 1),
(187, 'E00187', '孙文博', '男', 7, NULL, '市场总监',     181,  '2018-01-10', 26000.00, 1),
(188, 'E00188', '郭俊杰', '男', 8, NULL, '运营总监',     181,  '2016-11-01', 28000.00, 1);

-- 总部其余员工（189..210，共 22 人，分布于 2-7 部门，向各自部门总监汇报）
INSERT INTO dim_employee (
    emp_id, emp_no, emp_name, gender, dept_id, store_id, position, manager_id, hire_date, salary, status
)
SELECT
    188 + n AS emp_id,
    CONCAT('E', LPAD(188 + n, 5, '0')) AS emp_no,
    CONCAT(
        ELT(1 + CRC32(CONCAT('emp_ln_', n)) % 30,
            '李','王','张','刘','陈','杨','赵','黄','周','吴',
            '徐','孙','胡','朱','高','林','何','郭','马','罗',
            '梁','宋','郑','谢','韩','唐','冯','于','董','萧'),
        ELT(1 + CRC32(CONCAT('emp_fn_', n)) % 40,
            '伟','芳','敏','静','磊','洋','勇','艳','杰','娟',
            '涛','明','超','秀英','霞','平','刚','桂英','强','军',
            '婷','浩','宇','晨','雪','欣','博','雅','宁','琳',
            '凯','峰','鹏','璐','飞','佳','瑞','航','菲','哲')
    ) AS emp_name,
    ELT(1 + CRC32(CONCAT('emp_gd_', n)) % 2, '男', '女') AS gender,
    2 + (n - 1) % 6 AS dept_id,
    NULL AS store_id,
    CASE WHEN n <= 6 THEN '部门经理' ELSE '高级专员' END AS position,
    182 + (n - 1) % 6 AS manager_id,
    DATE_ADD('2018-01-01', INTERVAL (CRC32(CONCAT('emp_hd_', n)) % 2400) DAY) AS hire_date,
    CASE
        WHEN n <= 6 THEN 14000.00 + (CRC32(CONCAT('emp_sal_', n)) % 5) * 1000.00
        ELSE 8500.00 + (CRC32(CONCAT('emp_sal_', n)) % 6) * 800.00
    END AS salary,
    1 AS status
FROM util_seq
WHERE n <= 22;

-- 门店店长（30人，emp_id = (s-1)*6 + 1，向运营总监 188 汇报）
INSERT INTO dim_employee (
    emp_id, emp_no, emp_name, gender, dept_id, store_id, position, manager_id, hire_date, salary, status
)
SELECT
    (s.store_id - 1) * 6 + 1 AS emp_id,
    CONCAT('E', LPAD((s.store_id - 1) * 6 + 1, 5, '0')) AS emp_no,
    CONCAT(
        ELT(1 + CRC32(CONCAT('mgr_ln_', s.store_id)) % 30,
            '李','王','张','刘','陈','杨','赵','黄','周','吴',
            '徐','孙','胡','朱','高','林','何','郭','马','罗',
            '梁','宋','郑','谢','韩','唐','冯','于','董','萧'),
        ELT(1 + CRC32(CONCAT('mgr_fn_', s.store_id)) % 40,
            '伟','芳','敏','静','磊','洋','勇','艳','杰','娟',
            '涛','明','超','秀英','霞','平','刚','桂英','强','军',
            '婷','浩','宇','晨','雪','欣','博','雅','宁','琳',
            '凯','峰','鹏','璐','飞','佳','瑞','航','菲','哲')
    ) AS emp_name,
    ELT(1 + CRC32(CONCAT('mgr_gd_', s.store_id)) % 2, '男', '女') AS gender,
    8 AS dept_id,
    s.store_id,
    '店长' AS position,
    188 AS manager_id,
    LEAST(s.open_date, '2025-05-01') AS hire_date,
    CASE s.store_type
        WHEN '旗舰店' THEN 15000.00 + (CRC32(CONCAT('mgr_sal_', s.store_id)) % 4) * 1000.00
        WHEN '标准店' THEN 11500.00 + (CRC32(CONCAT('mgr_sal_', s.store_id)) % 4) * 800.00
        ELSE 9500.00 + (CRC32(CONCAT('mgr_sal_', s.store_id)) % 3) * 600.00
    END AS salary,
    s.status
FROM dim_store s;

-- 门店普通店员（150人，每店 5 人，emp_id = (s-1)*6 + k，k=2..6，向本店店长汇报）
INSERT INTO dim_employee (
    emp_id, emp_no, emp_name, gender, dept_id, store_id, position, manager_id, hire_date, salary, status
)
SELECT
    (s.store_id - 1) * 6 + k.n AS emp_id,
    CONCAT('E', LPAD((s.store_id - 1) * 6 + k.n, 5, '0')) AS emp_no,
    CONCAT(
        ELT(1 + CRC32(CONCAT('clk_ln_', s.store_id, '_', k.n)) % 30,
            '李','王','张','刘','陈','杨','赵','黄','周','吴',
            '徐','孙','胡','朱','高','林','何','郭','马','罗',
            '梁','宋','郑','谢','韩','唐','冯','于','董','萧'),
        ELT(1 + CRC32(CONCAT('clk_fn_', s.store_id, '_', k.n)) % 40,
            '伟','芳','敏','静','磊','洋','勇','艳','杰','娟',
            '涛','明','超','秀英','霞','平','刚','桂英','强','军',
            '婷','浩','宇','晨','雪','欣','博','雅','宁','琳',
            '凯','峰','鹏','璐','飞','佳','瑞','航','菲','哲')
    ) AS emp_name,
    ELT(1 + CRC32(CONCAT('clk_gd_', s.store_id, '_', k.n)) % 2, '男', '女') AS gender,
    8 AS dept_id,
    s.store_id,
    CASE WHEN k.n = 2 THEN '资深导购' ELSE '店员' END AS position,
    (s.store_id - 1) * 6 + 1 AS manager_id,
    DATE_ADD(s.open_date, INTERVAL (CRC32(CONCAT('clk_hd_', s.store_id, '_', k.n)) % 180) DAY) AS hire_date,
    CASE
        WHEN k.n = 2 THEN 6500.00 + (CRC32(CONCAT('clk_sal_', s.store_id, '_', k.n)) % 4) * 400.00
        ELSE 4800.00 + (CRC32(CONCAT('clk_sal_', s.store_id, '_', k.n)) % 5) * 300.00
    END AS salary,
    CASE WHEN s.status = 0 THEN 0 ELSE 1 END AS status
FROM dim_store s
CROSS JOIN (SELECT n FROM util_seq WHERE n BETWEEN 2 AND 6) k;

-- 确保所有员工入职日期不晚于 2025-06-01
UPDATE dim_employee SET hire_date = '2025-06-01' WHERE hire_date > '2025-06-01';

-- ------------------------------------------------------------
-- 4. 商品维度 dim_product（300个商品）
-- ------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_cat_price;
CREATE TEMPORARY TABLE tmp_cat_price (
    top_id    SMALLINT       PRIMARY KEY,
    min_price DECIMAL(10,2)  NOT NULL,
    max_price DECIMAL(10,2)  NOT NULL
);
INSERT INTO tmp_cat_price (top_id, min_price, max_price) VALUES
(1,   5.00,   80.00),   -- 食品饮料
(2,  10.00,  150.00),   -- 日化个护
(3,  20.00,  500.00),   -- 家居用品
(4, 200.00, 5000.00),   -- 数码家电
(5,  50.00,  800.00),   -- 服装鞋帽
(6,  30.00,  600.00);   -- 母婴用品

DROP TEMPORARY TABLE IF EXISTS tmp_product_seed;
CREATE TEMPORARY TABLE tmp_product_seed AS
SELECT
    seq.n AS product_id,
    CONCAT('SKU', LPAD(seq.n, 5, '0')) AS sku,
    c.category_id,
    c.category_name,
    1 + CRC32(CONCAT('prod_sup_', seq.n)) % 20 AS supplier_id,
    ELT(1 + CRC32(CONCAT('prod_brand_', seq.n)) % 12,
        '优品','悦生活','自然堂风','简居','智享','乐活','鲜享','舒雅','瑞家','新锐','安贝','臻选') AS brand,
    ELT(1 + CRC32(CONCAT('prod_unit_', c.parent_id)) % 4, '件','盒','瓶','套') AS unit,
    ROUND(
        p.min_price + (CRC32(CONCAT('prod_lp_', seq.n)) % 1000) / 1000.0 * (p.max_price - p.min_price),
        2
    ) AS list_price,
    (55 + CRC32(CONCAT('prod_cr_', seq.n)) % 26) / 100.0 AS cost_ratio,
    DATE_ADD('2021-01-01', INTERVAL (CRC32(CONCAT('prod_ld_', seq.n)) % 1400) DAY) AS launch_date,
    CASE WHEN CRC32(CONCAT('prod_act_', seq.n)) % 20 = 0 THEN 0 ELSE 1 END AS is_active
FROM (SELECT n FROM util_seq WHERE n <= 300) seq
JOIN dim_category c ON c.category_id = 7 + (seq.n - 1) % 24
JOIN tmp_cat_price p ON p.top_id = c.parent_id;

INSERT INTO dim_product (
    product_id, sku, product_name, category_id, supplier_id, brand, unit,
    cost_price, list_price, launch_date, is_active
)
SELECT
    product_id,
    sku,
    CONCAT(brand, category_name, '-', LPAD(product_id, 3, '0'), '型') AS product_name,
    category_id,
    supplier_id,
    brand,
    unit,
    ROUND(list_price * cost_ratio, 2) AS cost_price,
    list_price,
    launch_date,
    is_active
FROM tmp_product_seed;

-- ------------------------------------------------------------
-- 5. 客户维度 dim_customer（5000人）
--    包含约5%城市NULL、约8%出生日期NULL、少量故意重复手机号用于去重练习
-- ------------------------------------------------------------
INSERT INTO dim_customer (
    customer_id, customer_name, gender, birth_date, phone, city,
    member_level, register_date, register_store_id
)
SELECT
    seq.n AS customer_id,
    CONCAT(
        ELT(1 + CRC32(CONCAT('cust_ln_', seq.n)) % 30,
            '李','王','张','刘','陈','杨','赵','黄','周','吴',
            '徐','孙','胡','朱','高','林','何','郭','马','罗',
            '梁','宋','郑','谢','韩','唐','冯','于','董','萧'),
        ELT(1 + CRC32(CONCAT('cust_fn_', seq.n)) % 40,
            '伟','芳','敏','静','磊','洋','勇','艳','杰','娟',
            '涛','明','超','秀英','霞','平','刚','桂英','强','军',
            '婷','浩','宇','晨','雪','欣','博','雅','宁','琳',
            '凯','峰','鹏','璐','飞','佳','瑞','航','菲','哲')
    ) AS customer_name,
    ELT(1 + CRC32(CONCAT('cust_gd_', seq.n)) % 2, '男', '女') AS gender,
    CASE
        WHEN CRC32(CONCAT('cust_bd_null_', seq.n)) % 100 < 8 THEN NULL
        ELSE DATE_ADD('1965-01-01', INTERVAL (CRC32(CONCAT('cust_bd_', seq.n)) % 14500) DAY)
    END AS birth_date,
    -- 故意让约 1%（前 50 个编号之外每隔 100 号与前一位复用手机号）制造重复手机号练习场景
    CASE
        WHEN seq.n > 50 AND seq.n % 100 = 0
        THEN CONCAT('1', ELT(1 + CRC32(CONCAT('cust_ph_p_', seq.n - 1)) % 6, '38','39','50','86','88','99'),
                    LPAD(CRC32(CONCAT('cust_ph_n_', seq.n - 1)) % 100000000, 8, '0'))
        ELSE CONCAT('1', ELT(1 + CRC32(CONCAT('cust_ph_p_', seq.n)) % 6, '38','39','50','86','88','99'),
                    LPAD(CRC32(CONCAT('cust_ph_n_', seq.n)) % 100000000, 8, '0'))
    END AS phone,
    CASE
        WHEN CRC32(CONCAT('cust_city_null_', seq.n)) % 100 < 5 THEN NULL
        ELSE s.city
    END AS city,
    CASE
        WHEN CRC32(CONCAT('cust_lvl_', seq.n)) % 100 < 55 THEN '普通'
        WHEN CRC32(CONCAT('cust_lvl_', seq.n)) % 100 < 80 THEN '银卡'
        WHEN CRC32(CONCAT('cust_lvl_', seq.n)) % 100 < 95 THEN '金卡'
        ELSE '钻石'
    END AS member_level,
    DATE_ADD('2020-01-01', INTERVAL (CRC32(CONCAT('cust_rd_', seq.n)) % 2131) DAY) AS register_date,
    s.store_id AS register_store_id
FROM (SELECT n FROM util_seq WHERE n <= 5000) seq
JOIN dim_store s ON s.store_id = 1 + CRC32(CONCAT('cust_st_', seq.n)) % 27;

-- ------------------------------------------------------------
-- 6. 销售订单主表 fact_sales_order（约 3.5 万笔，剔除未开业/已关店区间）
--    基础单 30,000 笔（2024年13,500 + 2025年16,500，体现 ~22% 同比增长）
--    促销单 6,000 笔（双11 11-01~11-11 与 年终 12-15~12-31）
-- ------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_order;
CREATE TEMPORARY TABLE tmp_order (
    seed_id        INT          NOT NULL PRIMARY KEY,
    order_date     DATE         NOT NULL,
    order_time     DATETIME     NOT NULL,
    store_id       SMALLINT     NOT NULL,
    customer_id    INT          NULL,
    emp_id         INT          NOT NULL,
    channel        ENUM('门店','小程序','线上')          NOT NULL,
    payment_method ENUM('现金','银行卡','微信','支付宝') NOT NULL,
    is_promo       TINYINT      NOT NULL
);

-- 插入基础订单 1..30000
INSERT INTO tmp_order (
    seed_id, order_date, order_time, store_id, customer_id, emp_id, channel, payment_method, is_promo
)
SELECT
    seq.n AS seed_id,
    od.order_date,
    DATE_ADD(CAST(od.order_date AS DATETIME), INTERVAL (32400 + CRC32(CONCAT('ord_tm_', seq.n)) % 46800) SECOND) AS order_time,
    st.store_id,
    CASE
        WHEN CRC32(CONCAT('ord_has_cust_', seq.n)) % 100 < 20 THEN NULL
        ELSE FLOOR(POW(CRC32(CONCAT('ord_cust_', seq.n)) / 4294967296.0, 2) * 5000) + 1
    END AS customer_id,
    (st.store_id - 1) * 6 + 1 + (CRC32(CONCAT('ord_emp_', seq.n)) % 6) AS emp_id,
    CASE
        WHEN YEAR(od.order_date) = 2024 THEN
            CASE
                WHEN CRC32(CONCAT('ord_ch_', seq.n)) % 100 < 75 THEN '门店'
                WHEN CRC32(CONCAT('ord_ch_', seq.n)) % 100 < 92 THEN '小程序'
                ELSE '线上'
            END
        ELSE
            CASE
                WHEN CRC32(CONCAT('ord_ch_', seq.n)) % 100 < 65 THEN '门店'
                WHEN CRC32(CONCAT('ord_ch_', seq.n)) % 100 < 88 THEN '小程序'
                ELSE '线上'
            END
    END AS channel,
    CASE
        WHEN CRC32(CONCAT('ord_pm_', seq.n)) % 100 < 45 THEN '微信'
        WHEN CRC32(CONCAT('ord_pm_', seq.n)) % 100 < 82 THEN '支付宝'
        WHEN CRC32(CONCAT('ord_pm_', seq.n)) % 100 < 95 THEN '银行卡'
        ELSE '现金'
    END AS payment_method,
    0 AS is_promo
FROM (SELECT n FROM util_seq WHERE n <= 30000) seq
CROSS JOIN LATERAL (
    SELECT CASE
        WHEN seq.n <= 13500 THEN DATE_ADD('2024-01-01', INTERVAL (CRC32(CONCAT('ord_d24_', seq.n)) % 366) DAY)
        ELSE DATE_ADD('2025-01-01', INTERVAL (CRC32(CONCAT('ord_d25_', seq.n)) % 365) DAY)
    END AS order_date
) od
CROSS JOIN LATERAL (
    -- 利用偏态公式使前段门店（含旗舰店）订单权重更高，总体覆盖 1..30 门店
    SELECT FLOOR(POW(CRC32(CONCAT('ord_st_', seq.n)) / 4294967296.0, 1.5) * 30) + 1 AS store_id
) st;

-- 插入大促订单 30001..36000（2024年2,700笔 + 2025年3,300笔，集中在双11和年底大促）
INSERT INTO tmp_order (
    seed_id, order_date, order_time, store_id, customer_id, emp_id, channel, payment_method, is_promo
)
SELECT
    seq.n AS seed_id,
    od.order_date,
    DATE_ADD(CAST(od.order_date AS DATETIME), INTERVAL (32400 + CRC32(CONCAT('prm_tm_', seq.n)) % 46800) SECOND) AS order_time,
    st.store_id,
    CASE
        WHEN CRC32(CONCAT('prm_has_cust_', seq.n)) % 100 < 15 THEN NULL
        ELSE FLOOR(POW(CRC32(CONCAT('prm_cust_', seq.n)) / 4294967296.0, 2) * 5000) + 1
    END AS customer_id,
    (st.store_id - 1) * 6 + 1 + (CRC32(CONCAT('prm_emp_', seq.n)) % 6) AS emp_id,
    CASE
        WHEN YEAR(od.order_date) = 2024 THEN
            CASE
                WHEN CRC32(CONCAT('prm_ch_', seq.n)) % 100 < 60 THEN '门店'
                WHEN CRC32(CONCAT('prm_ch_', seq.n)) % 100 < 85 THEN '小程序'
                ELSE '线上'
            END
        ELSE
            CASE
                WHEN CRC32(CONCAT('prm_ch_', seq.n)) % 100 < 50 THEN '门店'
                WHEN CRC32(CONCAT('prm_ch_', seq.n)) % 100 < 80 THEN '小程序'
                ELSE '线上'
            END
    END AS channel,
    CASE
        WHEN CRC32(CONCAT('prm_pm_', seq.n)) % 100 < 48 THEN '微信'
        WHEN CRC32(CONCAT('prm_pm_', seq.n)) % 100 < 88 THEN '支付宝'
        WHEN CRC32(CONCAT('prm_pm_', seq.n)) % 100 < 97 THEN '银行卡'
        ELSE '现金'
    END AS payment_method,
    1 AS is_promo
FROM (SELECT n FROM util_seq WHERE n BETWEEN 30001 AND 36000) seq
CROSS JOIN LATERAL (
    SELECT CASE
        WHEN seq.n <= 32700 THEN
            CASE
                WHEN CRC32(CONCAT('prm_w24_', seq.n)) % 100 < 55
                THEN DATE_ADD('2024-11-01', INTERVAL (CRC32(CONCAT('prm_d24a_', seq.n)) % 11) DAY)
                ELSE DATE_ADD('2024-12-15', INTERVAL (CRC32(CONCAT('prm_d24b_', seq.n)) % 17) DAY)
            END
        ELSE
            CASE
                WHEN CRC32(CONCAT('prm_w25_', seq.n)) % 100 < 55
                THEN DATE_ADD('2025-11-01', INTERVAL (CRC32(CONCAT('prm_d25a_', seq.n)) % 11) DAY)
                ELSE DATE_ADD('2025-12-15', INTERVAL (CRC32(CONCAT('prm_d25b_', seq.n)) % 17) DAY)
            END
    END AS order_date
) od
CROSS JOIN LATERAL (
    SELECT FLOOR(POW(CRC32(CONCAT('prm_st_', seq.n)) / 4294967296.0, 1.5) * 30) + 1 AS store_id
) st;

-- 过滤掉早于门店开业日期的订单，以及已关店 S027 在 2025-10-01 之后的订单
DELETE t
FROM tmp_order t
JOIN dim_store s ON t.store_id = s.store_id
WHERE t.order_date < s.open_date
   OR (t.store_id = 27 AND t.order_date >= '2025-10-01');

-- 按时间顺序写入正式订单主表，使 order_id 随时间自增
INSERT INTO fact_sales_order (
    order_no, order_date, order_time, store_id, customer_id, emp_id,
    channel, payment_method, status
)
SELECT
    CONCAT('SO', DATE_FORMAT(t.order_date, '%Y%m%d'), LPAD(t.seed_id, 6, '0')) AS order_no,
    t.order_date,
    t.order_time,
    t.store_id,
    t.customer_id,
    t.emp_id,
    t.channel,
    t.payment_method,
    '已完成' AS status
FROM tmp_order t
ORDER BY t.order_time, t.seed_id;

-- 修正客户注册日期晚于下单日期的情况：将对应订单的 customer_id 置为 NULL（视为散客）
UPDATE fact_sales_order o
JOIN dim_customer c ON o.customer_id = c.customer_id
SET o.customer_id = NULL
WHERE c.register_date > o.order_date;

-- ------------------------------------------------------------
-- 7. 销售订单明细表 fact_sales_order_item（每单 1~5 行，平均 3 行 → 约 10.5 万行）
--    注意：gross_profit 为 GENERATED STORED 列，不可显式插值
-- ------------------------------------------------------------
INSERT INTO fact_sales_order_item (
    order_id, line_no, product_id, quantity, unit_price, discount_rate,
    sale_price, line_amount, cost_amount
)
SELECT
    calc.order_id,
    calc.line_no,
    calc.product_id,
    calc.quantity,
    calc.unit_price,
    calc.discount_rate,
    calc.sale_price,
    ROUND(calc.sale_price * calc.quantity, 2) AS line_amount,
    ROUND(calc.cost_price * calc.quantity, 2) AS cost_amount
FROM (
    SELECT
        o.order_id,
        k.n AS line_no,
        p.product_id,
        1 + CRC32(CONCAT('qty_', o.order_id, '_', k.n)) % 3 AS quantity,
        p.list_price AS unit_price,
        p.cost_price,
        dr.discount_rate,
        ROUND(p.list_price * dr.discount_rate, 2) AS sale_price
    FROM fact_sales_order o
    JOIN util_seq k ON k.n <= 1 + CRC32(CONCAT('ic_', o.order_id)) % 5
    JOIN dim_product p
      ON p.product_id = FLOOR(POW(CRC32(CONCAT('ip_', o.order_id, '-', k.n)) / 4294967296.0, 2) * 300) + 1
    CROSS JOIN LATERAL (
        SELECT
            CASE
                WHEN (MONTH(o.order_date) = 11 AND DAY(o.order_date) BETWEEN 1 AND 11)
                  OR (MONTH(o.order_date) = 12 AND DAY(o.order_date) BETWEEN 15 AND 31)
                THEN ELT(1 + CRC32(CONCAT('drp_', o.order_id, '_', k.n)) % 3, 0.800, 0.850, 0.900)
                ELSE
                    CASE
                        WHEN CRC32(CONCAT('drn_', o.order_id, '_', k.n)) % 100 < 60 THEN 1.000
                        WHEN CRC32(CONCAT('drn_', o.order_id, '_', k.n)) % 100 < 85 THEN 0.950
                        WHEN CRC32(CONCAT('drn_', o.order_id, '_', k.n)) % 100 < 95 THEN 0.900
                        ELSE 0.800
                    END
            END AS discount_rate
    ) dr
) calc;

-- ------------------------------------------------------------
-- 8. 回写订单主表金额与订单状态（3% 已取消、2% 已退货、95% 已完成）
-- ------------------------------------------------------------
UPDATE fact_sales_order o
JOIN (
    SELECT
        order_id,
        SUM(quantity) AS sum_qty,
        SUM(ROUND(unit_price * quantity, 2)) AS sum_gross,
        SUM(line_amount) AS sum_net
    FROM fact_sales_order_item
    GROUP BY order_id
) agg ON o.order_id = agg.order_id
SET
    o.total_qty       = agg.sum_qty,
    o.gross_amount    = agg.sum_gross,
    o.net_amount      = agg.sum_net,
    o.discount_amount = ROUND(agg.sum_gross - agg.sum_net, 2),
    o.status = CASE
        WHEN CRC32(CONCAT('st_', o.order_id)) % 100 < 3 THEN '已取消'
        WHEN CRC32(CONCAT('st_', o.order_id)) % 100 < 5 THEN '已退货'
        ELSE '已完成'
    END;

-- ------------------------------------------------------------
-- 9. 销售退货表 fact_sales_return（与订单 status='已退货' 严格 1:1）
-- ------------------------------------------------------------
INSERT INTO fact_sales_return (order_id, return_date, refund_amount, reason)
SELECT
    o.order_id,
    DATE_ADD(o.order_date, INTERVAL (1 + CRC32(CONCAT('ret_d_', o.order_id)) % 14) DAY) AS return_date,
    o.net_amount AS refund_amount,
    ELT(1 + CRC32(CONCAT('ret_r_', o.order_id)) % 5,
        '尺码或规格不符', '包装破损', '商品质量瑕疵', '买错/多拍', '七天无理由退货') AS reason
FROM fact_sales_order o
WHERE o.status = '已退货';

-- ------------------------------------------------------------
-- 10. 采购订单与采购明细（每店每月 3 单，2024-01 至 2025-12，仅已开业且未关闭月份）
-- ------------------------------------------------------------
INSERT INTO fact_purchase_order (po_no, supplier_id, store_id, order_date, expected_date, status, total_amount)
SELECT
    CONCAT('PO', REPLACE(m.ym, '-', ''), LPAD(s.store_id, 3, '0'), LPAD(seq.n, 2, '0')) AS po_no,
    1 + CRC32(CONCAT('po_sup_', s.store_id, '_', m.ym, '_', seq.n)) % 20 AS supplier_id,
    s.store_id,
    od.po_date AS order_date,
    DATE_ADD(od.po_date, INTERVAL (3 + CRC32(CONCAT('po_exp_', s.store_id, '_', m.ym, '_', seq.n)) % 5) DAY) AS expected_date,
    CASE
        WHEN CRC32(CONCAT('po_st_', s.store_id, '_', m.ym, '_', seq.n)) % 100 < 3 THEN '已取消'
        WHEN m.ym = '2025-12' AND DAY(od.po_date) >= 20 THEN '已下单'
        ELSE '已入库'
    END AS status,
    0.00 AS total_amount
FROM dim_store s
JOIN (
    SELECT DISTINCT ym
    FROM dim_date
    WHERE cal_year IN (2024, 2025)
) m ON LAST_DAY(STR_TO_DATE(CONCAT(m.ym, '-01'), '%Y-%m-%d')) >= s.open_date
   AND NOT (s.store_id = 27 AND m.ym >= '2025-10')
CROSS JOIN (SELECT n FROM util_seq WHERE n <= 3) seq
CROSS JOIN LATERAL (
    SELECT GREATEST(
        s.open_date,
        DATE_ADD(STR_TO_DATE(CONCAT(m.ym, '-01'), '%Y-%m-%d'), INTERVAL (CRC32(CONCAT('po_d_', s.store_id, '_', m.ym, '_', seq.n)) % 26) DAY)
    ) AS po_date
) od;

INSERT INTO fact_purchase_order_item (po_id, product_id, quantity, unit_cost, amount)
SELECT
    po.po_id,
    p.product_id,
    qty.q AS quantity,
    p.cost_price AS unit_cost,
    ROUND(qty.q * p.cost_price, 2) AS amount
FROM fact_purchase_order po
JOIN dim_product p ON p.supplier_id = po.supplier_id
CROSS JOIN LATERAL (
    SELECT 20 + CRC32(CONCAT('po_qty_', po.po_id, '-', p.product_id)) % 181 AS q
) qty
WHERE CRC32(CONCAT(po.po_id, '-', p.product_id)) % 100 < 40;

-- 保证每张采购单至少有1条明细（补充未命中 40% 阈值的采购单）
INSERT INTO fact_purchase_order_item (po_id, product_id, quantity, unit_cost, amount)
SELECT
    po.po_id,
    p.product_id,
    50 AS quantity,
    p.cost_price AS unit_cost,
    ROUND(50 * p.cost_price, 2) AS amount
FROM fact_purchase_order po
JOIN (
    SELECT supplier_id, MIN(product_id) AS min_pid
    FROM dim_product
    GROUP BY supplier_id
) mp ON mp.supplier_id = po.supplier_id
JOIN dim_product p ON p.product_id = mp.min_pid
WHERE NOT EXISTS (
    SELECT 1 FROM fact_purchase_order_item pi WHERE pi.po_id = po.po_id
);

UPDATE fact_purchase_order po
JOIN (
    SELECT po_id, SUM(amount) AS sum_amt
    FROM fact_purchase_order_item
    GROUP BY po_id
) t ON po.po_id = t.po_id
SET po.total_amount = t.sum_amt;

-- ------------------------------------------------------------
-- 11. 门店库存快照 fact_inventory（在营门店 × 在售商品）
--     约 10% 商品低于安全库存（on_hand_qty < safety_stock）
-- ------------------------------------------------------------
INSERT INTO fact_inventory (store_id, product_id, on_hand_qty, safety_stock, updated_at)
SELECT
    s.store_id,
    p.product_id,
    CASE
        WHEN CRC32(CONCAT('inv_low_', s.store_id, '_', p.product_id)) % 10 = 0
        THEN CRC32(CONCAT('inv_q1_', s.store_id, '_', p.product_id)) % 20
        ELSE 25 + CRC32(CONCAT('inv_q2_', s.store_id, '_', p.product_id)) % 276
    END AS on_hand_qty,
    20 + CRC32(CONCAT('inv_ss_', s.store_id, '_', p.product_id)) % 31 AS safety_stock,
    '2025-12-31 23:00:00' AS updated_at
FROM dim_store s
CROSS JOIN dim_product p
WHERE s.status = 1 AND p.is_active = 1;

-- ------------------------------------------------------------
-- 12. 门店月度销售目标 fact_sales_target
--     基于各店各月已完成订单实付总额浮动 0.85~1.15 倍，取整到千元
-- ------------------------------------------------------------
INSERT INTO fact_sales_target (store_id, ym, target_amount)
SELECT
    m.store_id,
    m.ym,
    GREATEST(
        10000.00,
        ROUND(
            m.actual_sales * (0.85 + (CRC32(CONCAT('tgt_', m.store_id, '_', m.ym)) % 31) / 100.0),
            -3
        )
    ) AS target_amount
FROM (
    SELECT
        o.store_id,
        DATE_FORMAT(o.order_date, '%Y-%m') AS ym,
        SUM(o.net_amount) AS actual_sales
    FROM fact_sales_order o
    WHERE o.status = '已完成'
    GROUP BY o.store_id, DATE_FORMAT(o.order_date, '%Y-%m')
) m;

-- ------------------------------------------------------------
-- 13. 运营费用事实表 fact_expense
--     门店每月：房租 + 人工 + 水电 + 隔月营销/物流；总部每月：办公 + 营销 + 其他
-- ------------------------------------------------------------
-- 13.1 门店每月房租、人工、水电（3条/月）
INSERT INTO fact_expense (dept_id, store_id, expense_date, expense_type, amount, remark)
SELECT
    8 AS dept_id,
    s.store_id,
    STR_TO_DATE(CONCAT(m.ym, '-05'), '%Y-%m-%d') AS expense_date,
    et.expense_type,
    CASE et.expense_type
        WHEN '房租' THEN ROUND(s.area_sqm * (CASE s.store_type WHEN '旗舰店' THEN 180 WHEN '标准店' THEN 140 ELSE 110 END) / 12, 2)
        WHEN '人工' THEN ROUND(35000 + (s.area_sqm * 15) + (CRC32(CONCAT('exp_hr_', s.store_id, '_', m.ym)) % 5000), 2)
        WHEN '水电' THEN ROUND(1200 + s.area_sqm * 2.5 + (CRC32(CONCAT('exp_ut_', s.store_id, '_', m.ym)) % 800), 2)
    END AS amount,
    CONCAT(s.store_name, ' ', m.ym, ' ', et.expense_type) AS remark
FROM dim_store s
JOIN (
    SELECT DISTINCT ym FROM dim_date WHERE cal_year IN (2024, 2025)
) m ON LAST_DAY(CONCAT(m.ym, '-01')) >= s.open_date
   AND NOT (s.store_id = 27 AND m.ym >= '2025-10')
CROSS JOIN (
    SELECT '房租' AS expense_type
    UNION ALL SELECT '人工'
    UNION ALL SELECT '水电'
) et;

-- 13.2 门店不定期营销与物流费用（双月营销、单月物流）
INSERT INTO fact_expense (dept_id, store_id, expense_date, expense_type, amount, remark)
SELECT
    8 AS dept_id,
    s.store_id,
    STR_TO_DATE(CONCAT(m.ym, '-18'), '%Y-%m-%d') AS expense_date,
    CASE WHEN CAST(RIGHT(m.ym, 2) AS UNSIGNED) % 2 = 0 THEN '营销' ELSE '物流' END AS expense_type,
    ROUND(2000 + (CRC32(CONCAT('exp_ml_', s.store_id, '_', m.ym)) % 6000), 2) AS amount,
    CONCAT(s.store_name, ' ', m.ym, ' 专项费用') AS remark
FROM dim_store s
JOIN (
    SELECT DISTINCT ym FROM dim_date WHERE cal_year IN (2024, 2025)
) m ON LAST_DAY(CONCAT(m.ym, '-01')) >= s.open_date
   AND NOT (s.store_id = 27 AND m.ym >= '2025-10');

-- 13.3 总部各部门每月费用（dept_id 2..7）
INSERT INTO fact_expense (dept_id, store_id, expense_date, expense_type, amount, remark)
SELECT
    d.dept_id,
    NULL AS store_id,
    STR_TO_DATE(CONCAT(m.ym, '-25'), '%Y-%m-%d') AS expense_date,
    CASE
        WHEN d.dept_id = 7 THEN '营销'
        WHEN d.dept_id IN (2, 3) THEN '其他'
        ELSE '办公'
    END AS expense_type,
    ROUND(12000 + (CRC32(CONCAT('exp_hq_', d.dept_id, '_', m.ym)) % 25000), 2) AS amount,
    CONCAT('总部-', d.dept_name, ' ', m.ym, ' 运营支出') AS remark
FROM dim_department d
CROSS JOIN (
    SELECT DISTINCT ym FROM dim_date WHERE cal_year IN (2024, 2025)
) m
WHERE d.dept_id BETWEEN 2 AND 7;

-- ------------------------------------------------------------
-- 14. 清理临时表并输出全库各表行数汇总
-- ------------------------------------------------------------
DROP TEMPORARY TABLE IF EXISTS tmp_cat_price;
DROP TEMPORARY TABLE IF EXISTS tmp_product_seed;
DROP TEMPORARY TABLE IF EXISTS tmp_order;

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
UNION ALL SELECT 'fact_expense',             COUNT(*) FROM fact_expense
UNION ALL SELECT 'sys_audit_log',            COUNT(*) FROM sys_audit_log;
