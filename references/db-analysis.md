# 现有数据库只读分析（R1）

目标：在写任何一行 SQL 之前，先把「有哪些表、字段是什么、数据长什么样、口径需要谁确认」变成可复用的《数据资产卡》与《口径确认单》。表名、字段名一律来自探查结果，不臆造。

## 0. 只读边界（先声明，再动手）

- 只执行 `SELECT` 与元数据查询；不执行 `INSERT/UPDATE/DELETE/DDL`，不建对象、不改配置、不装驱动到生产库。
- 使用只读账号；连接串、密码只从用户处临时获取，不写入任何产物、日志、脚本文件。
- 产物统一占位符：`<DB_HOST>`、`<DB_NAME>`、`<DB_SCHEMA>`、`<DB_USER>`、`<FR_SERVER>`。
- 大表统计走抽样或带时间过滤，避免 `COUNT(DISTINCT ...)` 全表扫描拖垮生产库。
- 元数据的行数多为**估算值**：MySQL `information_schema.tables.table_rows`、Oracle `all_tables.num_rows`、PG `pg_stat_user_tables.n_live_tup` 均依赖统计信息，需注明「估算」。

## 1. 四方言元数据探查 SQL

执行前替换 `<DB_NAME>` / `<DB_SCHEMA>` / `<table>`。脚本 `scripts/inspect_db.py` 会按方言输出同样的 SQL，并在驱动可用时只读执行。

### MySQL / MariaDB

```sql
-- 表与视图清单（table_rows 为估算）
SELECT table_schema, table_name, table_type, table_comment, table_rows
FROM information_schema.tables
WHERE table_schema = '<DB_NAME>'
ORDER BY table_type, table_name;

-- 字段清单
SELECT table_name, ordinal_position, column_name, data_type,
       character_maximum_length, numeric_precision, numeric_scale,
       is_nullable, column_default, column_comment
FROM information_schema.columns
WHERE table_schema = '<DB_NAME>'
ORDER BY table_name, ordinal_position;

-- 主键 / 索引
SELECT table_name, index_name, non_unique,
       GROUP_CONCAT(column_name ORDER BY seq_in_index) AS index_columns
FROM information_schema.statistics
WHERE table_schema = '<DB_NAME>'
GROUP BY table_name, index_name, non_unique;

-- 外键（关联键推导依据）
SELECT table_name, column_name, referenced_table_name, referenced_column_name
FROM information_schema.key_column_usage
WHERE table_schema = '<DB_NAME>' AND referenced_table_name IS NOT NULL;
```

### SQL Server

```sql
-- 物理表清单与估算行数（视图可另查 sys.views）
SELECT s.name AS schema_name, t.name AS table_name, t.type_desc,
       SUM(p.rows) AS approx_rows
FROM sys.tables t
JOIN sys.schemas s ON t.schema_id = s.schema_id
JOIN sys.partitions p ON t.object_id = p.object_id AND p.index_id IN (0, 1)
GROUP BY s.name, t.name, t.type_desc
ORDER BY s.name, t.name;

-- 字段清单
SELECT s.name AS schema_name, t.name AS table_name, c.column_id,
       c.name AS column_name, ty.name AS data_type,
       c.max_length, c.precision, c.scale, c.is_nullable, c.is_identity
FROM sys.columns c
JOIN sys.tables t ON c.object_id = t.object_id
JOIN sys.schemas s ON t.schema_id = s.schema_id
JOIN sys.types ty ON c.user_type_id = ty.user_type_id
ORDER BY s.name, t.name, c.column_id;

-- 索引列（STRING_AGG 需 SQL Server 2017+；低版本改用 FOR XML PATH）
SELECT t.name AS table_name, i.name AS index_name, i.is_unique,
       STRING_AGG(c.name, ', ') WITHIN GROUP (ORDER BY ic.key_ordinal) AS index_columns
FROM sys.indexes i
JOIN sys.tables t ON i.object_id = t.object_id
JOIN sys.index_columns ic ON i.object_id = ic.object_id AND i.index_id = ic.index_id
JOIN sys.columns c ON ic.object_id = c.object_id AND ic.column_id = c.column_id
WHERE i.name IS NOT NULL
GROUP BY t.name, i.name, i.is_unique;

-- 外键（关联键推导依据）
SELECT fk.name AS constraint_name,
       tp.name AS parent_table, cp.name AS parent_column,
       tr.name AS referenced_table, cr.name AS referenced_column
FROM sys.foreign_keys fk
JOIN sys.tables tp ON fk.parent_object_id = tp.object_id
JOIN sys.tables tr ON fk.referenced_object_id = tr.object_id
JOIN sys.foreign_key_columns fkc ON fk.object_id = fkc.constraint_object_id
JOIN sys.columns cp ON fkc.parent_object_id = cp.object_id AND fkc.parent_column_id = cp.column_id
JOIN sys.columns cr ON fkc.referenced_object_id = cr.object_id AND fkc.referenced_column_id = cr.column_id;
```

### Oracle

```sql
-- 表清单（num_rows 需统计信息已收集）
SELECT owner, table_name, num_rows, last_analyzed
FROM all_tables WHERE owner = '<DB_SCHEMA>' ORDER BY table_name;

-- 字段清单
SELECT owner, table_name, column_id, column_name, data_type,
       data_length, data_precision, data_scale, nullable
FROM all_tab_columns WHERE owner = '<DB_SCHEMA>'
ORDER BY table_name, column_id;

-- 主键 / 唯一键 / 外键约束
SELECT a.table_name, a.constraint_type, a.constraint_name,
       LISTAGG(b.column_name, ', ') WITHIN GROUP (ORDER BY b.position) AS constraint_columns
FROM all_constraints a
JOIN all_cons_columns b ON a.constraint_name = b.constraint_name AND a.owner = b.owner
WHERE a.owner = '<DB_SCHEMA>' AND a.constraint_type IN ('P', 'U', 'R')
GROUP BY a.table_name, a.constraint_type, a.constraint_name;

-- 外键关联（含被引用表）
SELECT a.table_name, a.constraint_name,
       r.table_name AS referenced_table,
       LISTAGG(b.column_name, ', ') WITHIN GROUP (ORDER BY b.position) AS fk_columns
FROM all_constraints a
JOIN all_cons_columns b ON a.constraint_name = b.constraint_name AND a.owner = b.owner
LEFT JOIN all_constraints r ON a.r_constraint_name = r.constraint_name AND a.r_owner = r.owner
WHERE a.owner = '<DB_SCHEMA>' AND a.constraint_type = 'R'
GROUP BY a.table_name, a.constraint_name, r.table_name;
```

### PostgreSQL

```sql
-- 表与视图清单
SELECT table_schema, table_name, table_type
FROM information_schema.tables
WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
ORDER BY table_schema, table_name;

-- 字段清单
SELECT table_schema, table_name, ordinal_position, column_name,
       data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
ORDER BY table_schema, table_name, ordinal_position;

-- 估算行数与统计时间
SELECT schemaname, relname, n_live_tup AS approx_rows, last_analyze
FROM pg_stat_user_tables ORDER BY schemaname, relname;

-- 索引定义
SELECT schemaname, tablename, indexname, indexdef
FROM pg_indexes WHERE schemaname = '<DB_SCHEMA>';

-- 外键（关联键推导依据）
SELECT tc.table_name, kcu.column_name,
       ccu.table_name AS referenced_table, ccu.column_name AS referenced_column
FROM information_schema.table_constraints tc
JOIN information_schema.key_column_usage kcu ON tc.constraint_name = kcu.constraint_name
JOIN information_schema.constraint_column_usage ccu ON tc.constraint_name = ccu.constraint_name
WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_schema = '<DB_SCHEMA>';
```

### 数据画像（通用，替换真实表名后执行）

```sql
-- 大表务必加左闭右开时间过滤，避免全表聚合
SELECT COUNT(*)                                  AS total_rows,
       COUNT(DISTINCT <dimension_column>)        AS dim_cardinality,
       SUM(CASE WHEN <measure_column> IS NULL THEN 1 ELSE 0 END) AS null_measure_rows,
       MIN(<date_column>)                       AS min_date,
       MAX(<date_column>)                       AS max_date
FROM <DB_SCHEMA>.<TABLE_NAME>
WHERE <date_column> >= '<PROBE_START>'
  AND <date_column> <  '<PROBE_END>';
```

## 2. 《数据资产卡》模板

每张与报表相关的表输出一行，并附字段明细表。

| 表名 | 用途推断 | 数据粒度 | 主键 | 时间字段 | 维度候选 | 度量候选 | 关联键 | 行数量级 | 风险标记 |
|---|---|---|---|---|---|---|---|---|---|
| `<TABLE>` | 由字段与注释推断，标注「待业务确认」 | 例如 一天×一组织×一产品 | `id` | `sale_date` | `region`、`product` | `amount`、`qty` | `region_id → dim_region.id` | 估算 10^7 | 无时间索引 |

字段明细：

| 字段 | 类型 | 可空 | 注释 | 角色（维度/度量/时间/键/标志） | 备注 |
|---|---|---|---|---|---|

推导规则：

- **维度候选**：低基数离散列（字符型、枚举、外键），基数 > 1 万时标注「前端下拉需搜索/分页」。
- **度量候选**：数值型且可聚合；金额字段必须区分含税/未税、币种，列入口径确认单。
- **时间字段**：`DATE/TIMESTAMP` 原生类型优先；若为字符串，标注「索引失效/需转换」。
- **关联键**：优先取自外键约束；无外键时按命名与值域匹配推断，标注「推断，需业务确认」。
- **软删除/有效标志**：`is_deleted`、`valid_flag`、`status` 之类的列必须列出，否则报表会多算或漏算。

## 3. 《口径确认单》模板（业务判断留给用户）

不代替用户决定口径，只把待确认项结构化列出，交由用户勾选或填写。

| # | 待确认项 | 常见取值 | 用户决定 |
|---|---|---|---|
| 1 | 指标计算式 | 求和 / 计数去重 / 加权平均 | ☐ |
| 2 | 完成率分母 | 计划值 / 上年同期 / 目标表 | ☐ |
| 3 | 分母为 0 或 NULL | 显示 0 / 显示「—」/ 置空 | ☐ |
| 4 | 去重键 | 订单号 / 客户+日期 / 明细 ID | ☐ |
| 5 | 时间粒度与截止 | 自然月 / 财务月；含不含当日 | ☐ |
| 6 | 时区与日期边界 | 数据库时区 / 业务时区 | ☐ |
| 7 | 金额口径 | 含税 / 未税；是否折币 | ☐ |
| 8 | 软删除与无效数据 | 过滤 `is_deleted=0` / `valid_flag=1` | ☐ |
| 9 | 基准月与回退 | 指定月无数据时是否回退到最早有效月 | ☐ |
| 10 | 组织/权限过滤 | 按用户所属组织做行级过滤 | ☐ |
| 11 | 排序与 TopN | 按金额降序 / 按时间升序 | ☐ |
| 12 | 空数据展示 | 补 0 / 补「无数据」状态位 | ☐ |

## 4. 风险判据（写入资产卡「风险标记」）

| 现象 | 后果 | 处理建议 |
|---|---|---|
| 行数 > 10^7 且无时间字段索引 | 数据集全表扫描，预览卡死 | 必带时间过滤 + 建议组合索引；改物化表 |
| 维度基数 > 10^4 | 参数下拉框卡死 | 改搜索控件 / 分页 / 层级树 |
| 时间列为字符串 | 范围比较失效、排序错 | 落库改原生类型或加函数索引 |
| 表无主键/唯一键 | 填报提交无法定位更新行 | 补业务主键，改用智能提交 |
| 度量列空值率高 | 完成率分母为 0、均值失真 | `NULLIF`、`COALESCE`、状态位区分 |
| 跨库/跨实例 JOIN | 性能差、权限复杂 | 落视图/ETL 到同一库 |
| 存在软删除列但 SQL 未过滤 | 指标虚高 | 写进口径确认单第 8 项 |
| 字段类型与参数控件类型不符 | `${p}` 隐式转换、索引失效 | 控件类型对齐列类型 |

## 5. 交付顺序

1. 《数据资产卡》（表级 + 字段级）
2. 《口径确认单》（待用户勾选）
3. 风险清单与建议（含性能与权限）
4. 附：本次探查执行的 SQL 清单（脱敏、只读），便于复核与复跑

用户未确认口径前，不进入 R2 生成最终 SQL；可先给「模板骨架」供评审。
