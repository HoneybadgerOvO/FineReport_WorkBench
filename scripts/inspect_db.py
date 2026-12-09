#!/usr/bin/env python3
"""FineReport 数据源只读元数据探查（R1 支撑）。

两种模式：
  1) 未给 --dsn：按方言输出可手工执行的探查 SQL 文件 + 资产卡骨架（默认，零依赖）。
  2) 给了 --dsn 且 sqlalchemy/驱动可用：只读 SELECT，结果落 CSV 与 summary.json。

安全边界：只执行 SELECT/WITH/SHOW 类语句；拒绝 DDL/DML；dsn 与密码绝不写入产物。
占位符：<DB_NAME> / <DB_SCHEMA> / <TABLE_NAME> / <PROBE_START> / <PROBE_END>。
"""
from __future__ import annotations

import argparse
import csv
import json
import re
import sys
from pathlib import Path

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

SQL_BANK = {
    "mysql": {
        "tables": """SELECT table_schema, table_name, table_type, table_comment, table_rows
FROM information_schema.tables
WHERE table_schema = '<DB_NAME>'
ORDER BY table_type, table_name;""",
        "columns": """SELECT table_name, ordinal_position, column_name, data_type,
       character_maximum_length, numeric_precision, numeric_scale,
       is_nullable, column_default, column_comment
FROM information_schema.columns
WHERE table_schema = '<DB_NAME>'
ORDER BY table_name, ordinal_position;""",
        "indexes": """SELECT table_name, index_name, non_unique,
       GROUP_CONCAT(column_name ORDER BY seq_in_index) AS index_columns
FROM information_schema.statistics
WHERE table_schema = '<DB_NAME>'
GROUP BY table_name, index_name, non_unique;""",
        "relations": """SELECT table_name, column_name, referenced_table_name, referenced_column_name
FROM information_schema.key_column_usage
WHERE table_schema = '<DB_NAME>' AND referenced_table_name IS NOT NULL;""",
    },
    "sqlserver": {
        "tables": """-- 物理表清单与估算行数（视图可另查 sys.views）
SELECT s.name AS schema_name, t.name AS table_name, t.type_desc,
       SUM(p.rows) AS approx_rows
FROM sys.tables t
JOIN sys.schemas s ON t.schema_id = s.schema_id
JOIN sys.partitions p ON t.object_id = p.object_id AND p.index_id IN (0, 1)
GROUP BY s.name, t.name, t.type_desc
ORDER BY s.name, t.name;""",
        "columns": """SELECT s.name AS schema_name, t.name AS table_name, c.column_id,
       c.name AS column_name, ty.name AS data_type,
       c.max_length, c.precision, c.scale, c.is_nullable, c.is_identity
FROM sys.columns c
JOIN sys.tables t ON c.object_id = t.object_id
JOIN sys.schemas s ON t.schema_id = s.schema_id
JOIN sys.types ty ON c.user_type_id = ty.user_type_id
ORDER BY s.name, t.name, c.column_id;""",
        "indexes": """SELECT t.name AS table_name, i.name AS index_name, i.is_unique,
       STRING_AGG(c.name, ', ') WITHIN GROUP (ORDER BY ic.key_ordinal) AS index_columns
FROM sys.indexes i
JOIN sys.tables t ON i.object_id = t.object_id
JOIN sys.index_columns ic ON i.object_id = ic.object_id AND i.index_id = ic.index_id
JOIN sys.columns c ON ic.object_id = c.object_id AND ic.column_id = c.column_id
WHERE i.name IS NOT NULL
GROUP BY t.name, i.name, i.is_unique;""",
        "relations": """SELECT fk.name AS constraint_name,
       tp.name AS parent_table, cp.name AS parent_column,
       tr.name AS referenced_table, cr.name AS referenced_column
FROM sys.foreign_keys fk
JOIN sys.tables tp ON fk.parent_object_id = tp.object_id
JOIN sys.tables tr ON fk.referenced_object_id = tr.object_id
JOIN sys.foreign_key_columns fkc ON fk.object_id = fkc.constraint_object_id
JOIN sys.columns cp ON fkc.parent_object_id = cp.object_id AND fkc.parent_column_id = cp.column_id
JOIN sys.columns cr ON fkc.referenced_object_id = cr.object_id AND fkc.referenced_column_id = cr.column_id;""",
    },
    "oracle": {
        "tables": """SELECT owner, table_name, num_rows, last_analyzed
FROM all_tables WHERE owner = '<DB_SCHEMA>' ORDER BY table_name;""",
        "columns": """SELECT owner, table_name, column_id, column_name, data_type,
       data_length, data_precision, data_scale, nullable
FROM all_tab_columns WHERE owner = '<DB_SCHEMA>'
ORDER BY table_name, column_id;""",
        "indexes": """SELECT a.table_name, a.constraint_type, a.constraint_name,
       LISTAGG(b.column_name, ', ') WITHIN GROUP (ORDER BY b.position) AS constraint_columns
FROM all_constraints a
JOIN all_cons_columns b ON a.constraint_name = b.constraint_name AND a.owner = b.owner
WHERE a.owner = '<DB_SCHEMA>' AND a.constraint_type IN ('P', 'U', 'R')
GROUP BY a.table_name, a.constraint_type, a.constraint_name;""",
        "relations": """SELECT a.table_name, a.constraint_name,
       r.table_name AS referenced_table,
       LISTAGG(b.column_name, ', ') WITHIN GROUP (ORDER BY b.position) AS fk_columns
FROM all_constraints a
JOIN all_cons_columns b ON a.constraint_name = b.constraint_name AND a.owner = b.owner
LEFT JOIN all_constraints r ON a.r_constraint_name = r.constraint_name AND a.r_owner = r.owner
WHERE a.owner = '<DB_SCHEMA>' AND a.constraint_type = 'R'
GROUP BY a.table_name, a.constraint_name, r.table_name;""",
    },
    "postgresql": {
        "tables": """SELECT table_schema, table_name, table_type
FROM information_schema.tables
WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
ORDER BY table_schema, table_name;""",
        "columns": """SELECT table_schema, table_name, ordinal_position, column_name,
       data_type, is_nullable, column_default
FROM information_schema.columns
WHERE table_schema NOT IN ('pg_catalog', 'information_schema')
ORDER BY table_schema, table_name, ordinal_position;""",
        "indexes": """SELECT schemaname, tablename, indexname, indexdef
FROM pg_indexes WHERE schemaname = '<DB_SCHEMA>';""",
        "row_estimates": """SELECT schemaname, relname, n_live_tup AS approx_rows, last_analyze
FROM pg_stat_user_tables
ORDER BY schemaname, relname;""",
        "relations": """SELECT tc.table_name, kcu.column_name,
       ccu.table_name AS referenced_table, ccu.column_name AS referenced_column
FROM information_schema.table_constraints tc
JOIN information_schema.key_column_usage kcu ON tc.constraint_name = kcu.constraint_name
JOIN information_schema.constraint_column_usage ccu ON tc.constraint_name = ccu.constraint_name
WHERE tc.constraint_type = 'FOREIGN KEY' AND tc.table_schema = '<DB_SCHEMA>';""",
    },
}

PROFILE_SQL = """-- 数据画像：替换真实表名与列名；大表务必带左闭右开时间过滤
SELECT COUNT(*)                                              AS total_rows,
       COUNT(DISTINCT <dimension_column>)                     AS dim_cardinality,
       SUM(CASE WHEN <measure_column> IS NULL THEN 1 ELSE 0 END) AS null_measure_rows,
       MIN(<date_column>)                                    AS min_date,
       MAX(<date_column>)                                    AS max_date
FROM <TABLE_NAME>
WHERE <date_column> >= '<PROBE_START>'
  AND <date_column> <  '<PROBE_END>';"""

FORBIDDEN = re.compile(
    r"\b(insert|update|delete|drop|alter|create|truncate|merge|grant|revoke|exec|execute|call|commit|rollback)\b",
    re.I,
)
ALLOWED_HEAD = re.compile(r"^\s*(select|with|show|describe|explain)\b", re.I)

INVENTORY_MD = """# 数据资产卡（待补全）

> 本文件由 inspect_db.py 生成骨架。行数多为统计信息估算值，需注明来源。
> 业务口径不在本文件决定，另见《口径确认单》（references/db-analysis.md 第 3 节）。

## 表级清单

| 表名 | 用途推断 | 数据粒度 | 主键 | 时间字段 | 维度候选 | 度量候选 | 关联键 | 行数量级 | 风险标记 |
|---|---|---|---|---|---|---|---|---|---|
| 待填写 | 待业务确认 | 待确认 | | | | | | | |

## 字段明细

| 字段 | 类型 | 可空 | 注释 | 角色 | 备注 |
|---|---|---|---|---|---|
| 待填写 | | | | 维度/度量/时间/键/标志 | |

## 风险清单

- [ ] 行数 > 10^7 且无时间字段索引
- [ ] 维度基数 > 10^4（前端下拉需搜索/分页）
- [ ] 时间列为字符串类型
- [ ] 表无主键/唯一键（影响填报提交）
- [ ] 度量列空值率高（完成率分母保护）
- [ ] 存在软删除/有效标志列，SQL 需过滤
- [ ] 跨库 JOIN 或隐式类型转换

## 本次探查

- 方言：{dialect}
- 执行模式：{mode}
- 输出目录：{out}
"""


def strip_comments(sql: str) -> str:
    sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
    sql = re.sub(r"--[^\n]*", " ", sql)
    return sql.strip()


def assert_readonly(sql: str) -> None:
    body = strip_comments(sql).rstrip().rstrip(";").strip()
    if not ALLOWED_HEAD.match(body):
        raise ValueError("拒绝执行：语句不是 SELECT/WITH/SHOW 类只读查询")
    if FORBIDDEN.search(body):
        raise ValueError("拒绝执行：检测到 DDL/DML 关键字")


def substitute(sql: str, args) -> str:
    mapping = {
        "<DB_NAME>": args.schema or "<DB_NAME>",
        "<DB_SCHEMA>": args.schema or "<DB_SCHEMA>",
        "<TABLE_NAME>": args.table or "<TABLE_NAME>",
        "<dimension_column>": args.dimension or "<dimension_column>",
        "<measure_column>": args.measure or "<measure_column>",
        "<date_column>": args.date_column or "<date_column>",
        "<PROBE_START>": args.probe_start or "<PROBE_START>",
        "<PROBE_END>": args.probe_end or "<PROBE_END>",
    }
    for k, v in mapping.items():
        sql = sql.replace(k, v)
    return sql


def write_sql_bank(out: Path, dialect: str, args) -> dict:
    bank = dict(SQL_BANK[dialect])
    bank["profile"] = PROFILE_SQL
    written = {}
    for name, sql in bank.items():
        text = substitute(sql, args)
        assert_readonly(text)
        path = out / f"{dialect}_{name}.sql"
        with path.open("w", encoding="utf-8", newline="\n") as f:
            f.write(text + "\n")
        written[name] = path.name
    return written


def try_execute(dsn: str, out: Path, dialect: str, args) -> str:
    """尝试用 sqlalchemy 只读执行；不可用或失败时返回降级原因。"""
    try:
        from sqlalchemy import create_engine, text as sa_text
    except ImportError:
        return "未安装 sqlalchemy（或对应数据库驱动），已降级为输出探查 SQL"

    try:
        engine = create_engine(dsn)
        summary = {}
        with engine.connect() as conn:
            for name, sql in SQL_BANK[dialect].items():
                q = substitute(sql, args)
                assert_readonly(q)
                result = conn.execute(sa_text(q.rstrip().rstrip(";")))
                rows = [dict(r._mapping) for r in result.fetchmany(5000)]
                csv_path = out / f"{dialect}_{name}.csv"
                if rows:
                    with csv_path.open("w", encoding="utf-8-sig", newline="") as f:
                        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
                        writer.writeheader()
                        writer.writerows(rows)
                summary[name] = {"rows_returned": len(rows), "csv": csv_path.name if rows else None}
        (out / "summary.json").write_text(
            json.dumps({"dialect": dialect, "queries": summary}, ensure_ascii=False, indent=2),
            encoding="utf-8",
        )
        return "已只读执行元数据查询，结果见 CSV 与 summary.json"
    except Exception as exc:  # 不回显连接串，避免泄露凭据
        msg = str(exc).split("\n")[0]
        msg = re.sub(r"://[^\s]+", "://<REDACTED>", msg)
        return f"连接/执行失败，已降级为输出探查 SQL：{msg}"
    finally:
        try:
            engine.dispose()
        except Exception:
            pass


def main() -> int:
    p = argparse.ArgumentParser(description="FineReport 数据源只读元数据探查")
    p.add_argument("--dialect", required=True, choices=sorted(SQL_BANK))
    p.add_argument("--out", default="./db-probe", help="输出目录")
    p.add_argument("--dsn", help="可选，SQLAlchemy 连接串；建议通过环境变量传入，不写入产物")
    p.add_argument("--schema", help="库名/模式名，替换 <DB_NAME>/<DB_SCHEMA>")
    p.add_argument("--table", help="画像目标表名")
    p.add_argument("--dimension", help="画像维度列")
    p.add_argument("--measure", help="画像度量列")
    p.add_argument("--date-column", dest="date_column", help="画像时间列")
    p.add_argument("--probe-start", dest="probe_start", help="画像起始日期")
    p.add_argument("--probe-end", dest="probe_end", help="画像结束日期")
    args = p.parse_args()

    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    written = write_sql_bank(out, args.dialect, args)

    if args.dsn:
        mode = try_execute(args.dsn, out, args.dialect, args)
    else:
        mode = "未提供 --dsn，输出可直接执行的只读探查 SQL（零依赖降级模式）"

    with (out / "db-inventory.md").open("w", encoding="utf-8", newline="\n") as f:
        f.write(INVENTORY_MD.format(dialect=args.dialect, mode=mode, out=str(out.resolve().name)))
    print(f"[inspect_db] 方言={args.dialect} 模式={mode}")
    print("[inspect_db] SQL 文件：" + ", ".join(written.values()))
    print("[inspect_db] 资产卡骨架：db-inventory.md")
    print("[inspect_db] 提示：行数多为统计信息估算值；业务口径请另填《口径确认单》。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
