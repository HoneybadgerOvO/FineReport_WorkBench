# FineReport 数据库代码模式（R2）

前置条件：表名、字段名来自 R1 的真实探查结果；口径项已由用户在《口径确认单》中确认。不臆造字段，不把模板占位符留在可交付 SQL 里。

## 1. 数据集 SQL 的四条硬约束

FineReport 会把数据集 SQL **包一层子查询**再做分页/过滤，因此若干写法在数据库客户端能跑、在设计器里却报错。

| # | 约束 | 错误写法 | 正确写法 |
|---|---|---|---|
| 1 | `CASE` 必须带 `WHEN` | `CASE amount >= 0 THEN 1 ELSE 0 END`（SQL Server 报 `">" 附近有语法错误`） | `CASE WHEN amount >= 0 THEN 1 ELSE 0 END` |
| 2 | 聚合函数参数内不得嵌子查询 | `MAX(SELECT ... )` / `SUM((SELECT ...))`（报「不能对包含聚合或子查询的表达式执行聚合函数」） | 先 `ROW_NUMBER() OVER (...)`，再用 `MAX(CASE WHEN rn=1 THEN ... END)` 条件聚合 |
| 3 | `ORDER BY` 不用 SELECT 输出别名 | `SELECT a+b AS total ... ORDER BY total`（外层子查询看不到别名，报「列名 total 无效」） | 引用源表原始列名或派生表实际列名 |
| 4 | 参数三处一致 | SQL 写 `${region}`，模板参数叫 `area`，控件名叫 `Region` | 模板参数名 = 数据集 `${param}` 名 = 参数面板控件名，完全一致（含大小写） |

### 参数写法与安全

```sql
-- 字符串替换式（帆软最常用，注意注入风险）
WHERE sale_date >= '${date_begin}'
  AND sale_date <  '${date_end}'
  AND ('${region}' = '' OR region = '${region}')   -- 参数为空时取全量

-- 预编译绑定式（推荐用于自由文本参数）
WHERE region = ?
```

- `${param}` 是**字符串替换**，参数未传值时会拼成 `col = ''` 导致空集，必须写 `('${p}' = '' OR col = '${p}')` 兜底。
- 自由文本参数优先用 `?` 预编译绑定；`${}` 场景须限制控件值域（下拉/日期）、避免拼接用户输入。
- 日期区间用**左闭右开**（`>= begin AND < end+1`），避免 `BETWEEN` 丢掉当天时间戳数据；`end+1` 由上层控件传入（示例中名为 `date_end_plus_one`）或按第 4 节方言函数计算，跨库写法见第 4 节。
- 导出副本替换源表名后，必须核对源表名残留次数为 0，否则会静默查到空数据或错数据。

## 2. 标准骨架：维度全组合 + 左连接

用于「某月某组织无数据也要显示行」的场景（指标卡、对比图、同期对照）。单边无数据不能整行缺失，需单独标识状态。

```sql
WITH dim AS (
  SELECT r.region, m.yrmonth
  FROM (SELECT DISTINCT region FROM dim_region) r
  CROSS JOIN (
    SELECT DISTINCT yrmonth FROM dim_month
    WHERE month_start >= '${date_begin}'
      AND month_start <  '${date_end_plus_one}'
  ) m
),
fact AS (
  SELECT region, yrmonth, SUM(amount) AS amt
  FROM sales
  WHERE sale_date >= '${date_begin}'
    AND sale_date <  '${date_end_plus_one}'
    AND valid_flag = 1
  GROUP BY region, yrmonth
)
SELECT dim.region,
       dim.yrmonth,
       COALESCE(fact.amt, 0) AS amt,
       CASE WHEN fact.amt IS NULL THEN '无数据' ELSE '有数据' END AS data_state
FROM dim
LEFT JOIN fact ON dim.region = fact.region AND dim.yrmonth = fact.yrmonth
ORDER BY dim.region, dim.yrmonth;
```

`ORDER BY` 用派生表实际列名（`dim.region`），不使用输出别名。

## 3. 常用模式

### 最早有效月（避开聚合内子查询）

```sql
WITH ranked AS (
  SELECT region, yrmonth, amount,
         ROW_NUMBER() OVER (PARTITION BY region ORDER BY yrmonth) AS rn
  FROM sales
  WHERE amount IS NOT NULL AND valid_flag = 1
)
SELECT region,
       MAX(CASE WHEN rn = 1 THEN yrmonth END)  AS first_valid_month,
       MAX(CASE WHEN rn = 1 THEN amount END)   AS first_valid_amount
FROM ranked
GROUP BY region;
```

基准月应支持**回退到最早有效月**，否则指定基准月无数据时整列为空。

### 环比 / 同比（窗口函数）

```sql
WITH monthly AS (
  SELECT region, yrmonth, SUM(amount) AS amt
  FROM sales
  WHERE sale_date >= '${date_begin}' AND sale_date < '${date_end_plus_one}'
    AND valid_flag = 1
  GROUP BY region, yrmonth
),
calc AS (
  SELECT region, yrmonth, amt,
         LAG(amt, 1)  OVER (PARTITION BY region ORDER BY yrmonth) AS prev_month_amt,
         LAG(amt, 12) OVER (PARTITION BY region ORDER BY yrmonth) AS prev_year_amt
  FROM monthly
)
SELECT region, yrmonth, amt,
       -- 增长率：(当期 - 上期) / 上期；若口径需「当期 / 上期」比值，去掉「- prev_*」即可。乘 1.0 避免整数除法截断
       COALESCE((amt - prev_month_amt) * 1.0 / NULLIF(prev_month_amt, 0), 0) AS mom_growth_rate,
       COALESCE((amt - prev_year_amt)  * 1.0 / NULLIF(prev_year_amt, 0), 0)  AS yoy_growth_rate
FROM calc
ORDER BY region, yrmonth;
```

`LAG` 需 MySQL 8+ / SQL Server 2012+ / Oracle / PostgreSQL；MySQL 5.7 用自连接实现。增长率与比值的具体定义以《口径确认单》为准。

### 分组 TopN

```sql
WITH agg AS (
  SELECT region, product, SUM(amount) AS amt
  FROM sales
  WHERE sale_date >= '${date_begin}' AND sale_date < '${date_end_plus_one}'
  GROUP BY region, product
),
ranked AS (
  SELECT region, product, amt,
         ROW_NUMBER() OVER (PARTITION BY region ORDER BY amt DESC) AS rn
  FROM agg
)
SELECT region, product, amt FROM ranked WHERE rn <= 10 ORDER BY region, rn;
```

### 完成率与分母保护

```sql
SELECT region,
       actual,
       target,
       COALESCE(actual * 1.0 / NULLIF(target, 0), 0) AS completion_rate
FROM target_table;
```

分母为 0 或 NULL 时按《口径确认单》第 3 项决定显示 0 / 「—」/ 置空，不自行决定。

## 4. 跨方言差异（改写时逐项核对）

| 需求 | MySQL | SQL Server | Oracle | PostgreSQL |
|---|---|---|---|---|
| 当前日期 | `CURDATE()` | `CAST(GETDATE() AS DATE)` | `TRUNC(SYSDATE)` | `CURRENT_DATE` |
| 日期加 N 天 | `DATE_ADD(d, INTERVAL N DAY)` | `DATEADD(DAY, N, d)` | `d + N` | `d + INTERVAL 'N day'` |
| 月份格式 | `DATE_FORMAT(d, '%Y-%m')` | `FORMAT(d, 'yyyy-MM')` | `TO_CHAR(d, 'YYYY-MM')` | `TO_CHAR(d, 'YYYY-MM')` |
| 字符串拼接 | `CONCAT(a, b)` | `CONCAT(a, b)` 或 `a + b` | `a \|\| b` | `a \|\| b` |
| 空值兜底 | `COALESCE` / `IFNULL` | `COALESCE` / `ISNULL` | `COALESCE` / `NVL` | `COALESCE` |
| 前 N 行 | `LIMIT N` | `TOP (N)` | `FETCH FIRST N ROWS ONLY` | `LIMIT N` |
| 分页 | `LIMIT N OFFSET M` | `OFFSET M ROWS FETCH NEXT N ROWS ONLY` | 同左（12c+） | `LIMIT N OFFSET M` |
| 标识符引号 | `` `col` `` | `[col]` | `"col"` | `"col"` |
| 类型转换 | `CAST(x AS CHAR)` | `CAST(x AS VARCHAR(50))` | `TO_CHAR(x)` | `x::text` |

FineReport 会把 SQL 包外层子查询，因此 `TOP` / `LIMIT` / `ORDER BY` 的位置与别名可见性需在设计器里实测，不能只信数据库客户端。

## 5. 视图 / 存储过程 / 物化表

| 手段 | 适用 | 注意 |
|---|---|---|
| 视图 | 复用复杂 JOIN、屏蔽敏感列、统一口径 | 视图里避免再套参数；权限按视图授予 |
| 存储过程数据集 | 多步计算、临时表、需要过程逻辑 | 帆软「存储过程数据集」按方言调用；返回游标/结果集形态各版本不同，先在实机跑通 |
| 物化/汇总表 | 千万级事实表、固定粒度指标 | 需调度刷新，标数据截止时间，避免与实时口径混用 |

调用形态（**须在目标版本实机验证**）：

```sql
-- MySQL
CALL rpt_sales('${date_begin}', '${date_end}');
-- SQL Server
EXEC rpt_sales @date_begin = '${date_begin}', @date_end = '${date_end}';
-- Oracle（包内过程，返回游标时按帆软数据集配置）
BEGIN rpt_pkg.sales('${date_begin}', '${date_end}', :cur); END;
```

## 6. 填报提交 SQL

- 优先用「模板 → 报表填报属性 → 智能提交」绑定表与主键，由引擎生成 INSERT/UPDATE，减少手写 SQL 与注入风险。
- 自定义提交示例（值来自控件/单元格，须做类型与长度校验）：

```sql
-- 示意：替换为 R1 探查得到的真实 schema、表名与字段
UPDATE rpt.target_table
SET amount      = ${amount},
    update_time = CURRENT_TIMESTAMP   -- 按方言替换 GETDATE() / SYSTIMESTAMP / NOW()
WHERE id = ${id};
```

- 检查点：主键/唯一约束冲突、数据校验规则是否拦截、提交按钮事件是否选「提交入库」、事务是否覆盖多表提交、`contentPane.verifyAndWriteReport()` 是否在自定义 JS 中调用。
- 无主键表无法定位更新行，回到 R1 补业务主键。

## 7. 性能与防拖库

1. 数据集 SQL 必带时间/组织过滤，禁止无过滤全表 `SELECT`。
2. 显式列清单，禁止 `SELECT *`。
3. 预估返回行数；超过阈值改聚合、分页、行式引擎或物化表。
4. 用 `EXPLAIN` / 执行计划确认过滤条件命中索引；关注隐式类型转换导致索引失效。
5. 前端避免一次性 `getData()` 拉全量；大报表用行式引擎或分页查询。

## 8. 静态门禁对照（`scripts/validate_sql.py`）

| 编号 | 检查 | 级别 |
|---|---|---|
| S01 | 禁止 `SELECT *` | FAIL |
| S02 | 存在 `WHERE` 过滤（无过滤需显式豁免注释） | FAIL |
| S05 | `CASE` 语法必须是 `CASE WHEN ... THEN` | FAIL |
| S06 | 聚合函数内不得嵌子查询 | FAIL |
| S08 | 不得出现真实 IP、凭据关键字、本机绝对路径 | FAIL |
| S09 | 表/字段占位符与 TODO 必须替换 | FAIL |
| S12 | 禁止多语句拼接（分号后仍有语句） | FAIL |
| S03 | `${param}` 参数名与声明的参数清单一致 | WARN |
| S04 | `ORDER BY` 疑似使用输出别名 | WARN |
| S07 | 除法未见 `NULLIF` 或 `CASE WHEN` 分母保护 | WARN |
| S10 | `${}` 字符串替换的注入风险提示 | WARN |
| S11 | 未见行数上限/分页 | WARN |

FAIL 必须修复重跑；WARN 记入交付说明。

## 9. 交付前自查

- [ ] 表名、字段名来自 R1 探查结果，无臆造、无残留占位符
- [ ] 口径确认单已由用户确认，分母/去重/时间粒/软删除已落进 SQL
- [ ] 四条硬约束逐条核对（CASE、聚合内子查询、ORDER BY 别名、参数三处一致）
- [ ] 参数为空有全量兜底，日期区间左闭右开
- [ ] `validate_sql.py` 无 FAIL，WARN 已记录
- [ ] 在设计器「数据集预览」实机跑通，返回行数与预估一致
- [ ] 产物已脱敏，无真实 IP / 账号 / 绝对路径
