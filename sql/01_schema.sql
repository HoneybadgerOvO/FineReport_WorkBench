-- ============================================================
-- 01_schema.sql
-- 创建 biz_report 全部表结构、约束与索引（共 20 张表，含 2 张辅助工具表）
-- 适用版本：MySQL 8.0.16+
-- ============================================================

SET NAMES utf8mb4;
USE biz_report;

-- 按外键依赖倒序清理旧表，确保脚本可重复执行
DROP TABLE IF EXISTS util_seq;
DROP TABLE IF EXISTS util_digit;
DROP TABLE IF EXISTS sys_audit_log;
DROP TABLE IF EXISTS fact_expense;
DROP TABLE IF EXISTS fact_sales_target;
DROP TABLE IF EXISTS fact_inventory;
DROP TABLE IF EXISTS fact_purchase_order_item;
DROP TABLE IF EXISTS fact_purchase_order;
DROP TABLE IF EXISTS fact_sales_return;
DROP TABLE IF EXISTS fact_sales_order_item;
DROP TABLE IF EXISTS fact_sales_order;
DROP TABLE IF EXISTS dim_date;
DROP TABLE IF EXISTS dim_customer;
DROP TABLE IF EXISTS dim_product;
DROP TABLE IF EXISTS dim_supplier;
DROP TABLE IF EXISTS dim_category;
DROP TABLE IF EXISTS dim_employee;
DROP TABLE IF EXISTS dim_department;
DROP TABLE IF EXISTS dim_store;
DROP TABLE IF EXISTS dim_region;

-- ------------------------------------------------------------
-- 1. 大区维度表 dim_region
-- ------------------------------------------------------------
CREATE TABLE dim_region (
    region_id   TINYINT      NOT NULL COMMENT '大区ID（主键）',
    region_name VARCHAR(20)  NOT NULL COMMENT '大区名称',
    PRIMARY KEY (region_id),
    UNIQUE KEY uk_region_name (region_name)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='大区维度表';

-- ------------------------------------------------------------
-- 2. 门店维度表 dim_store
-- ------------------------------------------------------------
CREATE TABLE dim_store (
    store_id   SMALLINT                         NOT NULL COMMENT '门店ID（主键）',
    store_code VARCHAR(10)                      NOT NULL COMMENT '门店编码，如 S001',
    store_name VARCHAR(50)                      NOT NULL COMMENT '门店名称',
    region_id  TINYINT                          NOT NULL COMMENT '所属大区ID',
    city       VARCHAR(20)                      NOT NULL COMMENT '所在城市',
    store_type ENUM('旗舰店','标准店','社区店') NOT NULL COMMENT '门店类型',
    open_date  DATE                             NOT NULL COMMENT '开业日期',
    area_sqm   DECIMAL(8,2)                     NOT NULL COMMENT '营业面积（平方米）',
    status     TINYINT                          NOT NULL DEFAULT 1 COMMENT '门店状态：1营业 0关闭',
    PRIMARY KEY (store_id),
    UNIQUE KEY uk_store_code (store_code),
    KEY idx_store_region (region_id),
    CONSTRAINT fk_store_region FOREIGN KEY (region_id) REFERENCES dim_region (region_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='门店维度表';

-- ------------------------------------------------------------
-- 3. 部门维度表 dim_department（自引用层级）
-- ------------------------------------------------------------
CREATE TABLE dim_department (
    dept_id        TINYINT     NOT NULL COMMENT '部门ID（主键）',
    dept_name      VARCHAR(30) NOT NULL COMMENT '部门名称',
    parent_dept_id TINYINT     NULL     COMMENT '上级部门ID，顶级部门为NULL',
    PRIMARY KEY (dept_id),
    KEY idx_dept_parent (parent_dept_id),
    CONSTRAINT fk_dept_parent FOREIGN KEY (parent_dept_id) REFERENCES dim_department (dept_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='部门维度表';

-- ------------------------------------------------------------
-- 4. 员工维度表 dim_employee（自引用汇报链）
-- ------------------------------------------------------------
CREATE TABLE dim_employee (
    emp_id     INT                 NOT NULL COMMENT '员工ID（主键）',
    emp_no     VARCHAR(10)         NOT NULL COMMENT '工号，如 E00001',
    emp_name   VARCHAR(20)         NOT NULL COMMENT '员工姓名',
    gender     ENUM('男','女')     NOT NULL COMMENT '性别',
    dept_id    TINYINT             NOT NULL COMMENT '所属部门ID',
    store_id   SMALLINT            NULL     COMMENT '所属门店ID，总部员工为NULL',
    position   VARCHAR(20)         NOT NULL COMMENT '岗位名称',
    manager_id INT                 NULL     COMMENT '直属上级员工ID，最高层为NULL',
    hire_date  DATE                NOT NULL COMMENT '入职日期',
    salary     DECIMAL(10,2)       NOT NULL COMMENT '月薪（元）',
    status     TINYINT             NOT NULL DEFAULT 1 COMMENT '在职状态：1在职 0离职',
    PRIMARY KEY (emp_id),
    UNIQUE KEY uk_emp_no (emp_no),
    KEY idx_emp_dept (dept_id),
    KEY idx_emp_store (store_id),
    KEY idx_emp_manager (manager_id),
    CONSTRAINT fk_emp_dept FOREIGN KEY (dept_id) REFERENCES dim_department (dept_id),
    CONSTRAINT fk_emp_store FOREIGN KEY (store_id) REFERENCES dim_store (store_id),
    CONSTRAINT fk_emp_manager FOREIGN KEY (manager_id) REFERENCES dim_employee (emp_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='员工维度表';

-- ------------------------------------------------------------
-- 5. 商品品类维度表 dim_category（两级自引用树）
-- ------------------------------------------------------------
CREATE TABLE dim_category (
    category_id   SMALLINT    NOT NULL COMMENT '品类ID（主键）',
    category_name VARCHAR(30) NOT NULL COMMENT '品类名称',
    parent_id     SMALLINT    NULL     COMMENT '父品类ID，一级品类为NULL',
    level         TINYINT     NOT NULL COMMENT '层级：1一级品类 2二级品类',
    PRIMARY KEY (category_id),
    KEY idx_cat_parent (parent_id),
    CONSTRAINT fk_cat_parent FOREIGN KEY (parent_id) REFERENCES dim_category (category_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='商品品类维度表';

-- ------------------------------------------------------------
-- 6. 供应商维度表 dim_supplier
-- ------------------------------------------------------------
CREATE TABLE dim_supplier (
    supplier_id   SMALLINT    NOT NULL COMMENT '供应商ID（主键）',
    supplier_name VARCHAR(50) NOT NULL COMMENT '供应商名称',
    city          VARCHAR(20) NOT NULL COMMENT '所在城市',
    contact_phone VARCHAR(20) NOT NULL COMMENT '联系电话（虚构）',
    rating        TINYINT     NOT NULL COMMENT '评级：1至5分',
    PRIMARY KEY (supplier_id),
    CONSTRAINT chk_supplier_rating CHECK (rating BETWEEN 1 AND 5)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='供应商维度表';

-- ------------------------------------------------------------
-- 7. 商品维度表 dim_product
-- ------------------------------------------------------------
CREATE TABLE dim_product (
    product_id   INT           NOT NULL COMMENT '商品ID（主键）',
    sku          VARCHAR(20)   NOT NULL COMMENT '商品SKU编码',
    product_name VARCHAR(80)   NOT NULL COMMENT '商品名称',
    category_id  SMALLINT      NOT NULL COMMENT '所属叶子品类ID',
    supplier_id  SMALLINT      NOT NULL COMMENT '主供应商ID',
    brand        VARCHAR(30)   NOT NULL COMMENT '品牌',
    unit         VARCHAR(10)   NOT NULL COMMENT '计量单位',
    cost_price   DECIMAL(10,2) NOT NULL COMMENT '标准进货成本价（元）',
    list_price   DECIMAL(10,2) NOT NULL COMMENT '标准零售吊牌价（元）',
    launch_date  DATE          NOT NULL COMMENT '上市日期',
    is_active    TINYINT       NOT NULL DEFAULT 1 COMMENT '是否在售：1在售 0下架',
    PRIMARY KEY (product_id),
    UNIQUE KEY uk_product_sku (sku),
    KEY idx_product_category (category_id),
    KEY idx_product_supplier (supplier_id),
    CONSTRAINT fk_product_category FOREIGN KEY (category_id) REFERENCES dim_category (category_id),
    CONSTRAINT fk_product_supplier FOREIGN KEY (supplier_id) REFERENCES dim_supplier (supplier_id),
    CONSTRAINT chk_product_price CHECK (list_price >= cost_price AND cost_price > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='商品维度表';

-- ------------------------------------------------------------
-- 8. 客户/会员维度表 dim_customer
-- ------------------------------------------------------------
CREATE TABLE dim_customer (
    customer_id       INT                                    NOT NULL COMMENT '客户ID（主键）',
    customer_name     VARCHAR(20)                            NOT NULL COMMENT '客户姓名',
    gender            ENUM('男','女')                        NOT NULL COMMENT '性别',
    birth_date        DATE                                   NULL     COMMENT '出生日期（部分缺失为NULL）',
    phone             VARCHAR(20)                            NOT NULL COMMENT '手机号码（虚构，含少量重复供去重练习）',
    city              VARCHAR(20)                            NULL     COMMENT '常驻城市（部分缺失为NULL）',
    member_level      ENUM('普通','银卡','金卡','钻石')      NOT NULL COMMENT '会员等级',
    register_date     DATE                                   NOT NULL COMMENT '注册日期',
    register_store_id SMALLINT                               NOT NULL COMMENT '注册门店ID',
    PRIMARY KEY (customer_id),
    KEY idx_customer_phone (phone),
    KEY idx_customer_reg_store (register_store_id),
    CONSTRAINT fk_customer_reg_store FOREIGN KEY (register_store_id) REFERENCES dim_store (store_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='客户会员维度表';

-- ------------------------------------------------------------
-- 9. 日期维度表 dim_date
-- ------------------------------------------------------------
CREATE TABLE dim_date (
    date_key     INT        NOT NULL COMMENT '日期整型键 YYYYMMDD（主键）',
    full_date    DATE       NOT NULL COMMENT '完整日期',
    cal_year     SMALLINT   NOT NULL COMMENT '年份',
    cal_quarter  TINYINT    NOT NULL COMMENT '季度（1-4）',
    cal_month    TINYINT    NOT NULL COMMENT '月份（1-12）',
    cal_day      TINYINT    NOT NULL COMMENT '日（1-31）',
    week_of_year TINYINT    NOT NULL COMMENT '年内第几周（ISO周1-53）',
    day_of_week  TINYINT    NOT NULL COMMENT '星期几：1=周一…7=周日',
    is_weekend   TINYINT    NOT NULL COMMENT '是否周末：1是 0否',
    is_holiday   TINYINT    NOT NULL DEFAULT 0 COMMENT '是否节假日（简化标记：元旦/五一/国庆）：1是 0否',
    ym           CHAR(7)    NOT NULL COMMENT '年月字符串 YYYY-MM',
    PRIMARY KEY (date_key),
    UNIQUE KEY uk_full_date (full_date),
    KEY idx_date_ym (ym)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='日期维度表';

-- ------------------------------------------------------------
-- 10. 销售订单主表 fact_sales_order
-- ------------------------------------------------------------
CREATE TABLE fact_sales_order (
    order_id        BIGINT                                   NOT NULL AUTO_INCREMENT COMMENT '订单ID（主键）',
    order_no        VARCHAR(24)                              NOT NULL COMMENT '订单编号',
    order_date      DATE                                     NOT NULL COMMENT '下单日期',
    order_time      DATETIME                                 NOT NULL COMMENT '下单精确时间',
    store_id        SMALLINT                                 NOT NULL COMMENT '销售门店ID',
    customer_id     INT                                      NULL     COMMENT '会员ID，散客为NULL',
    emp_id          INT                                      NOT NULL COMMENT '收银/导购员工ID',
    channel         ENUM('门店','小程序','线上')             NOT NULL COMMENT '销售渠道',
    payment_method  ENUM('现金','银行卡','微信','支付宝')    NOT NULL COMMENT '支付方式',
    status          ENUM('已完成','已取消','已退货')         NOT NULL COMMENT '订单状态',
    total_qty       INT                                      NOT NULL DEFAULT 0 COMMENT '订单总件数',
    gross_amount    DECIMAL(12,2)                            NOT NULL DEFAULT 0.00 COMMENT '吊牌总额（折前）',
    discount_amount DECIMAL(12,2)                            NOT NULL DEFAULT 0.00 COMMENT '折扣优惠总额',
    net_amount      DECIMAL(12,2)                            NOT NULL DEFAULT 0.00 COMMENT '实付净额（折后）',
    created_at      TIMESTAMP                                NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '记录创建时间',
    PRIMARY KEY (order_id),
    UNIQUE KEY uk_order_no (order_no),
    KEY idx_order_date (order_date),
    KEY idx_store_date (store_id, order_date),
    KEY idx_customer (customer_id),
    KEY idx_emp (emp_id),
    CONSTRAINT fk_order_store FOREIGN KEY (store_id) REFERENCES dim_store (store_id),
    CONSTRAINT fk_order_customer FOREIGN KEY (customer_id) REFERENCES dim_customer (customer_id),
    CONSTRAINT fk_order_emp FOREIGN KEY (emp_id) REFERENCES dim_employee (emp_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='销售订单主表';

-- ------------------------------------------------------------
-- 11. 销售订单明细表 fact_sales_order_item
-- ------------------------------------------------------------
CREATE TABLE fact_sales_order_item (
    item_id       BIGINT        NOT NULL AUTO_INCREMENT COMMENT '明细ID（主键）',
    order_id      BIGINT        NOT NULL COMMENT '所属订单ID',
    line_no       TINYINT       NOT NULL COMMENT '订单内行号（从1开始）',
    product_id    INT           NOT NULL COMMENT '商品ID',
    quantity      INT           NOT NULL COMMENT '购买数量',
    unit_price    DECIMAL(10,2) NOT NULL COMMENT '商品标价（吊牌单价）',
    discount_rate DECIMAL(4,3)  NOT NULL COMMENT '折扣率，如 0.850 表示八五折',
    sale_price    DECIMAL(10,2) NOT NULL COMMENT '成交单价 = ROUND(unit_price * discount_rate, 2)',
    line_amount   DECIMAL(12,2) NOT NULL COMMENT '行实付金额 = sale_price * quantity',
    cost_amount   DECIMAL(12,2) NOT NULL COMMENT '行成本金额 = cost_price * quantity',
    gross_profit  DECIMAL(12,2) GENERATED ALWAYS AS (line_amount - cost_amount) STORED COMMENT '行毛利（生成列）',
    PRIMARY KEY (item_id),
    UNIQUE KEY uk_order_line (order_id, line_no),
    KEY idx_product (product_id),
    CONSTRAINT fk_item_order FOREIGN KEY (order_id) REFERENCES fact_sales_order (order_id),
    CONSTRAINT fk_item_product FOREIGN KEY (product_id) REFERENCES dim_product (product_id),
    CONSTRAINT chk_item_qty CHECK (quantity > 0),
    CONSTRAINT chk_item_discount CHECK (discount_rate > 0 AND discount_rate <= 1)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='销售订单明细表';

-- ------------------------------------------------------------
-- 12. 销售退货表 fact_sales_return
-- ------------------------------------------------------------
CREATE TABLE fact_sales_return (
    return_id     INT           NOT NULL AUTO_INCREMENT COMMENT '退货ID（主键）',
    order_id      BIGINT        NOT NULL COMMENT '关联原订单ID（一单最多一条整单退货）',
    return_date   DATE          NOT NULL COMMENT '退货日期',
    refund_amount DECIMAL(12,2) NOT NULL COMMENT '退款金额',
    reason        VARCHAR(50)   NOT NULL COMMENT '退货原因',
    PRIMARY KEY (return_id),
    UNIQUE KEY uk_return_order (order_id),
    KEY idx_return_date (return_date),
    CONSTRAINT fk_return_order FOREIGN KEY (order_id) REFERENCES fact_sales_order (order_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='销售退货事实表';

-- ------------------------------------------------------------
-- 13. 采购订单主表 fact_purchase_order
-- ------------------------------------------------------------
CREATE TABLE fact_purchase_order (
    po_id         INT                                  NOT NULL AUTO_INCREMENT COMMENT '采购单ID（主键）',
    po_no         VARCHAR(24)                          NOT NULL COMMENT '采购单号',
    supplier_id   SMALLINT                             NOT NULL COMMENT '供应商ID',
    store_id      SMALLINT                             NOT NULL COMMENT '收货门店ID',
    order_date    DATE                                 NOT NULL COMMENT '下单日期',
    expected_date DATE                                 NOT NULL COMMENT '预计到货日期',
    status        ENUM('已下单','已入库','已取消')     NOT NULL COMMENT '采购单状态',
    total_amount  DECIMAL(14,2)                        NOT NULL DEFAULT 0.00 COMMENT '采购总金额',
    PRIMARY KEY (po_id),
    UNIQUE KEY uk_po_no (po_no),
    KEY idx_po_supplier (supplier_id),
    KEY idx_po_store_date (store_id, order_date),
    CONSTRAINT fk_po_supplier FOREIGN KEY (supplier_id) REFERENCES dim_supplier (supplier_id),
    CONSTRAINT fk_po_store FOREIGN KEY (store_id) REFERENCES dim_store (store_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='采购订单主表';

-- ------------------------------------------------------------
-- 14. 采购订单明细表 fact_purchase_order_item
-- ------------------------------------------------------------
CREATE TABLE fact_purchase_order_item (
    po_item_id INT           NOT NULL AUTO_INCREMENT COMMENT '采购明细ID（主键）',
    po_id      INT           NOT NULL COMMENT '所属采购单ID',
    product_id INT           NOT NULL COMMENT '商品ID',
    quantity   INT           NOT NULL COMMENT '采购数量',
    unit_cost  DECIMAL(10,2) NOT NULL COMMENT '采购单价',
    amount     DECIMAL(14,2) NOT NULL COMMENT '采购金额 = quantity * unit_cost',
    PRIMARY KEY (po_item_id),
    KEY idx_poitem_po (po_id),
    KEY idx_poitem_product (product_id),
    CONSTRAINT fk_poitem_po FOREIGN KEY (po_id) REFERENCES fact_purchase_order (po_id),
    CONSTRAINT fk_poitem_product FOREIGN KEY (product_id) REFERENCES dim_product (product_id),
    CONSTRAINT chk_poitem_qty CHECK (quantity > 0)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='采购订单明细表';

-- ------------------------------------------------------------
-- 15. 门店库存快照表 fact_inventory
-- ------------------------------------------------------------
CREATE TABLE fact_inventory (
    store_id     SMALLINT NOT NULL COMMENT '门店ID',
    product_id   INT      NOT NULL COMMENT '商品ID',
    on_hand_qty  INT      NOT NULL COMMENT '当前在手库存数量',
    safety_stock INT      NOT NULL COMMENT '安全库存阈值',
    updated_at   DATETIME NOT NULL COMMENT '库存最后更新时间',
    PRIMARY KEY (store_id, product_id),
    KEY idx_inv_product (product_id),
    CONSTRAINT fk_inv_store FOREIGN KEY (store_id) REFERENCES dim_store (store_id),
    CONSTRAINT fk_inv_product FOREIGN KEY (product_id) REFERENCES dim_product (product_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='门店库存事实表';

-- ------------------------------------------------------------
-- 16. 门店月度销售目标表 fact_sales_target
-- ------------------------------------------------------------
CREATE TABLE fact_sales_target (
    target_id     INT           NOT NULL AUTO_INCREMENT COMMENT '目标记录ID（主键）',
    store_id      SMALLINT      NOT NULL COMMENT '门店ID',
    ym            CHAR(7)       NOT NULL COMMENT '考核年月 YYYY-MM',
    target_amount DECIMAL(14,2) NOT NULL COMMENT '月度销售目标额（元）',
    PRIMARY KEY (target_id),
    UNIQUE KEY uk_target_store_ym (store_id, ym),
    CONSTRAINT fk_target_store FOREIGN KEY (store_id) REFERENCES dim_store (store_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='门店月度销售目标表';

-- ------------------------------------------------------------
-- 17. 费用事实表 fact_expense
-- ------------------------------------------------------------
CREATE TABLE fact_expense (
    expense_id   INT                                                         NOT NULL AUTO_INCREMENT COMMENT '费用ID（主键）',
    dept_id      TINYINT                                                     NOT NULL COMMENT '归属部门ID',
    store_id     SMALLINT                                                    NULL     COMMENT '归属门店ID，总部费用为NULL',
    expense_date DATE                                                        NOT NULL COMMENT '费用发生日期',
    expense_type ENUM('房租','人工','水电','营销','物流','办公','其他')      NOT NULL COMMENT '费用科目',
    amount       DECIMAL(12,2)                                               NOT NULL COMMENT '费用金额（元）',
    remark       VARCHAR(100)                                                NULL     COMMENT '备注说明',
    PRIMARY KEY (expense_id),
    KEY idx_exp_date (expense_date),
    KEY idx_exp_store_date (store_id, expense_date),
    KEY idx_exp_dept (dept_id),
    CONSTRAINT fk_exp_dept FOREIGN KEY (dept_id) REFERENCES dim_department (dept_id),
    CONSTRAINT fk_exp_store FOREIGN KEY (store_id) REFERENCES dim_store (store_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='运营费用事实表';

-- ------------------------------------------------------------
-- 18. 系统审计日志表 sys_audit_log
-- ------------------------------------------------------------
CREATE TABLE sys_audit_log (
    log_id     BIGINT                         NOT NULL AUTO_INCREMENT COMMENT '日志ID（主键）',
    table_name VARCHAR(64)                    NOT NULL COMMENT '变更表名',
    action     ENUM('INSERT','UPDATE','DELETE') NOT NULL COMMENT '操作类型',
    record_id  BIGINT                         NOT NULL COMMENT '变更记录主键值',
    old_value  JSON                           NULL     COMMENT '变更前JSON快照',
    new_value  JSON                           NULL     COMMENT '变更后JSON快照',
    changed_by VARCHAR(64)                    NOT NULL COMMENT '操作人',
    changed_at DATETIME                       NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '变更时间',
    PRIMARY KEY (log_id),
    KEY idx_audit_table_time (table_name, changed_at)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='系统审计日志表';

-- ------------------------------------------------------------
-- 19. 辅助工具表：数字表 util_digit（0-9）与序列号表 util_seq（1-100000）
-- ------------------------------------------------------------
CREATE TABLE util_digit (
    d TINYINT NOT NULL COMMENT '数字 0-9',
    PRIMARY KEY (d)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='辅助数字表（0-9）';

CREATE TABLE util_seq (
    n INT NOT NULL COMMENT '连续整数 1-100000',
    PRIMARY KEY (n)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COLLATE=utf8mb4_0900_ai_ci COMMENT='辅助连续数字序列表（1-100000）';
