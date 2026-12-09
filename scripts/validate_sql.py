#!/usr/bin/env python3
"""FineReport 数据集 SQL 静态门禁（R2 支撑）。

用法：python validate_sql.py <file.sql> [--params p1,p2] [--output report.md] [--allow-placeholders]
退出码：存在 FAIL 返回 1，否则 0。WARN 不阻断但必须记入交付说明。
"""
from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")


def strip_comments(sql: str) -> str:
    sql = re.sub(r"/\*.*?\*/", " ", sql, flags=re.S)
    sql = re.sub(r"--[^\n]*", " ", sql)
    return sql


def strip_strings(sql: str) -> str:
    return re.sub(r"'(?:''|[^'])*'", "''", sql)


def add(results, code, level, title, detail):
    results.append((code, level, title, detail))


def check(raw: str, params: list[str] | None, allow_placeholders: bool) -> list[tuple]:
    r: list[tuple] = []
    no_comment = strip_comments(raw)
    code = strip_strings(no_comment)
    low = code.lower()

    # S01 SELECT *
    if re.search(r"\bselect\s+\*", low):
        add(r, "S01", "FAIL", "禁止 SELECT *", "改为显式字段列表，避免字段变更与全列返回")
    else:
        add(r, "S01", "PASS", "显式字段列表", "未发现 SELECT *")

    # S02 过滤条件
    if re.search(r"\bwhere\b", low):
        add(r, "S02", "PASS", "存在 WHERE 过滤", "已带过滤条件")
    elif "-- allow-full-scan" in raw.lower():
        add(r, "S02", "WARN", "显式豁免全表扫描", "含 -- allow-full-scan 豁免注释，需确认性能可接受")
    else:
        add(r, "S02", "FAIL", "缺少 WHERE 过滤", "数据集 SQL 必带时间/组织过滤，防止拖库")

    # S03 参数清单一致性（${param} 常写在字符串字面量内，不能用去字符串后的 code）
    found = sorted(set(re.findall(r"\$\{([A-Za-z_]\w*)\}", no_comment)))
    if params is None:
        add(r, "S03", "WARN", "未提供参数清单", f"发现参数 {found or '无'}；用 --params 声明后可核对三处一致")
    else:
        missing = [p for p in params if p not in found]
        extra = [p for p in found if p not in params]
        if missing or extra:
            add(r, "S03", "WARN", "参数清单不一致",
                f"声明未使用={missing}；SQL 未声明={extra}；核对模板参数/数据集参数/控件名")
        else:
            add(r, "S03", "PASS", "参数清单一致", f"参数={found or '无'}")

    # S04 ORDER BY 输出别名（仅检查未带表/派生表前缀的裸别名）
    aliases = set(re.findall(r"\bas\s+([a-z_]\w*)", low))
    order_tail = " ".join(re.findall(r"\border\s+by\s+([^;)]+)", low))
    risky = sorted(a for a in aliases if re.search(r"(?<!\.)\b" + re.escape(a) + r"\b", order_tail))
    if risky:
        add(r, "S04", "WARN", "ORDER BY 疑似使用输出别名",
            f"别名 {risky} 出现在 ORDER BY；引擎会包外层子查询，改用源表原始列名")
    else:
        add(r, "S04", "PASS", "ORDER BY 未见别名风险", "—")

    # S05 CASE 语法
    if re.search(r"\bcase\s+(?!when\b)[a-z_]\w*\s*(>=|<=|<>|!=|=|>|<)", low):
        add(r, "S05", "FAIL", "CASE 语法错误", "必须写 CASE WHEN 条件 THEN ... END")
    else:
        add(r, "S05", "PASS", "CASE 语法正确", "—")

    # S06 聚合函数内嵌子查询
    if re.search(r"\b(max|min|sum|avg|count)\s*\(\s*\(?\s*select\b", low):
        add(r, "S06", "FAIL", "聚合函数内嵌子查询", "改用 ROW_NUMBER() OVER (...) + 条件聚合")
    else:
        add(r, "S06", "PASS", "聚合内未见子查询", "—")

    # S07 分母保护
    has_zero_guard = "nullif" in low or re.search(r"\bcase\s+when\b[^;]*?(?:=\s*0|>\s*0|<>\s*0|!=\s*0)", low)
    if "/" in code and not has_zero_guard:
        add(r, "S07", "WARN", "除法未见 NULLIF", "完成率等分母需 NULLIF(target, 0) 或 CASE WHEN 防除零")
    else:
        add(r, "S07", "PASS", "分母保护", "—")

    # S08 脱敏
    leaks = []
    if re.search(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", raw):
        leaks.append("疑似真实 IP")
    if re.search(r"\b(password|passwd|pwd|secret|api[_-]?key)\s*[=:]\s*['\"]?(?!<)[^'\"\s]", raw, re.I):
        leaks.append("疑似凭据赋值")
    if re.search(r"[A-Za-z]:\\|/home/|/Users/", raw):
        leaks.append("本机绝对路径")
    if leaks:
        add(r, "S08", "FAIL", "脱敏检查失败", "、".join(leaks) + "；改用 <DB_HOST>/<ADMIN_PWD> 等占位符")
    else:
        add(r, "S08", "PASS", "未发现敏感信息", "—")

    # S09 占位符残留
    ph = [t for t in ("<TABLE_NAME>", "<TABLE>", "<dimension_column>", "<measure_column>",
                      "<date_column>", "<column>", "TODO", "CHANGEME") if t in raw]
    if ph:
        lvl = "WARN" if allow_placeholders else "FAIL"
        add(r, "S09", lvl, "表/字段占位符未替换", f"残留 {ph}；替换为 R1 探查得到的真实名称")
    else:
        add(r, "S09", "PASS", "无残留占位符", "—")

    # S10 参数注入风险（${} 在字符串内，用 no_comment 判定；? 绑定用去字符串后的 code 判定）
    if "${" in no_comment and "?" not in code:
        add(r, "S10", "WARN", "${} 为字符串替换", "自由文本参数优先用 ? 预编译绑定；限制控件值域")
    else:
        add(r, "S10", "PASS", "参数绑定方式", "—")

    # S11 行数上限
    if not re.search(r"\blimit\b|\btop\s*(?:\(|\d+)|\bfetch\s+first\b|\boffset\b|\brownum\b", low):
        add(r, "S11", "WARN", "未见行数上限/分页", "预估返回行数；超阈值改分页、聚合或行式引擎")
    else:
        add(r, "S11", "PASS", "存在行数限制", "—")

    # S12 多语句
    body = re.sub(r";\s*$", "", code.strip())
    if ";" in body and re.search(r";\s*\S", body):
        add(r, "S12", "FAIL", "疑似多语句拼接", "数据集 SQL 只保留单条 SELECT，防止注入与执行异常")
    else:
        add(r, "S12", "PASS", "单条语句", "—")

    return r


def render(path: Path, params, results) -> str:
    fail = [x for x in results if x[1] == "FAIL"]
    warn = [x for x in results if x[1] == "WARN"]
    lines = [
        "# SQL 静态门禁报告",
        "",
        f"- 文件：`{path.name}`",
        f"- 参数清单：{', '.join(params) if params is not None else '未提供'}",
        f"- 结论：{'不可交付（存在 FAIL）' if fail else '可交付'}",
        f"- 统计：FAIL {len(fail)} / WARN {len(warn)} / PASS {len(results) - len(fail) - len(warn)}",
        "",
        "| 编号 | 级别 | 项目 | 说明 |",
        "|---|---|---|---|",
    ]
    for code, level, title, detail in results:
        safe_detail = detail.replace("|", "\\|")
        lines.append(f"| {code} | {level} | {title} | {safe_detail} |")
    lines += ["", "> WARN 不阻断交付，但必须写入交付说明；FAIL 必须修复后重跑。", ""]
    return "\n".join(lines)


def main() -> int:
    p = argparse.ArgumentParser(description="FineReport 数据集 SQL 静态门禁")
    p.add_argument("sql_file")
    p.add_argument("--params", help="逗号分隔的模板参数名，如 date_begin,date_end,region")
    p.add_argument("--output", help="报告输出路径（.md）")
    p.add_argument("--allow-placeholders", action="store_true", help="把占位符残留降为 WARN（评审草稿用）")
    args = p.parse_args()

    path = Path(args.sql_file)
    if not path.is_file():
        print(f"[validate_sql] 文件不存在或不可读：{path.name}", file=sys.stderr)
        return 2
    raw = path.read_text(encoding="utf-8-sig")
    params = [x.strip() for x in args.params.split(",") if x.strip()] if args.params else None
    results = check(raw, params, args.allow_placeholders)
    report = render(path, params, results)

    if args.output:
        with Path(args.output).open("w", encoding="utf-8", newline="\n") as f:
            f.write(report)
        print(f"[validate_sql] 报告已写入 {args.output}")
    print(report)
    return 1 if any(x[1] == "FAIL" for x in results) else 0


if __name__ == "__main__":
    sys.exit(main())
