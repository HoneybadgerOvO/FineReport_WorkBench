-- FineReport 数据集 SQL 起稿模板（11.x）
-- 口径：模板类型 cpt/frm | 方言 SQL Server 示例 | 参数 date_begin,date_end_plus_one,region | 交付形态 SQL 文件
-- 使用说明：
--   1) 表名与字段名必须替换为 R1 探查得到的真实名称，不臆造字段。
--   2) 参数三处一致：模板参数名 = 数据集参数名 = 参数面板控件名。
--   3) 日期区间统一采用 YYYY-MM-DD 左闭右开；date_end_plus_one 由控件或视图提供，避免 BETWEEN 丢时间戳数据。
--   4) 口径项（分母、去重键、软删除、基准月）须以用户确认的《口径确认单》为准。
--   5) 交付前运行：python scripts/validate_sql.py <本文件> --params date_begin,date_end_plus_one,region
--   6) 预期 WARN：S10（${} 字符串替换提示，自由文本参数建议改 ? 绑定）、S11（未见行数上限）。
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
  FROM rpt_sales
  WHERE sale_date >= '${date_begin}'
    AND sale_date <  '${date_end_plus_one}'
    AND valid_flag = 1
    AND ('${region}' = '' OR region = '${region}')
  GROUP BY region, yrmonth
)
SELECT dim.region,
       dim.yrmonth,
       COALESCE(fact.amt, 0) AS amt,
       CASE WHEN fact.amt IS NULL THEN '无数据' ELSE '有数据' END AS data_state
FROM dim
LEFT JOIN fact ON dim.region = fact.region AND dim.yrmonth = fact.yrmonth
ORDER BY dim.region, dim.yrmonth;
