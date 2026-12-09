#!/usr/bin/env python3
"""FineReport 前端 JS 事件门禁（R3 支撑）。

用法：python validate_js.py <file.js> [--no-node] [--allow-domain cdn.example.com] [--output report.md]
退出码：存在 FAIL 返回 1，否则 0。node 不可用时 J01 标记「未验证」，需在交付说明中写明。
"""
from __future__ import annotations

import argparse
import re
import subprocess
import sys
from pathlib import Path

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

PLACEHOLDER_URL = re.compile(r"https?://<[^>]+>[^\s\"']*")
JS_TOKEN_RE = re.compile(
    r'("(?:\\.|[^"\\])*"|\'(?:\\.|[^\'\\])*\'|`(?:\\.|[^`\\])*`|/\*.*?\*/|//[^\n]*)',
    re.S,
)


def strip_comments(text: str) -> str:
    """移除 JS 块注释与行注释，保留字符串与模板字面量中的 //（如 URL）。"""
    def _repl(m: re.Match[str]) -> str:
        tok = m.group(0)
        return " " if tok.startswith(("/*", "//")) else tok

    return JS_TOKEN_RE.sub(_repl, text)


def strip_strings(text: str) -> str:
    """将 JS 字符串与模板字面量替换为占位，避免公式字符串触发误报。"""
    def _repl(m: re.Match[str]) -> str:
        tok = m.group(0)
        return '""' if tok[0] in ('"', "'", "`") else tok

    return JS_TOKEN_RE.sub(_repl, text)


def add(results, code, level, title, detail):
    results.append((code, level, title, detail))


def check(raw: str, path: Path, no_node: bool, allowed_domains: list[str]) -> list[tuple]:
    r: list[tuple] = []
    code = strip_comments(raw)
    code_no_str = strip_strings(code)
    head = "\n".join(raw.splitlines()[:8])

    # J01 语法
    if no_node:
        add(r, "J01", "WARN", "JS 语法未验证", "指定 --no-node；交付说明需标注「JS 语法项未验证」")
    else:
        try:
            proc = subprocess.run(["node", "--check", str(path)], capture_output=True, text=True)
            if proc.returncode == 0:
                add(r, "J01", "PASS", "node --check 通过", "语法正确")
            else:
                err = (proc.stderr or proc.stdout).strip().splitlines()[:3]
                add(r, "J01", "FAIL", "JS 语法错误", " / ".join(err) or "node --check 返回非零")
        except FileNotFoundError:
            add(r, "J01", "WARN", "JS 语法未验证", "未找到 node；可加 --no-node，并在交付说明中标注未验证")

    # J02 脱敏
    leaks = []
    if re.search(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", raw):
        leaks.append("疑似真实 IP")
    if re.search(r"\b(password|passwd|pwd|secret|api[_-]?key)\s*[:=]\s*['\"]?(?!<)[^'\"\s]", raw, re.I):
        leaks.append("疑似凭据赋值")
    if re.search(r"[A-Za-z]:\\|/home/|/Users/", raw):
        leaks.append("本机绝对路径")
    if leaks:
        add(r, "J02", "FAIL", "脱敏检查失败", "、".join(leaks) + "；改用 <FR_SERVER>/<ADMIN_PWD> 占位符")
    else:
        add(r, "J02", "PASS", "未发现敏感信息", "—")

    # J03 跨域直连第三方域名
    clean = PLACEHOLDER_URL.sub("", raw)
    hosts = [
        h for h in re.findall(r"https?://([^\s\"'/]+)", clean)
        if h and not h.startswith("<") and h.split(":")[0].lower() not in ("localhost", "127.0.0.1")
    ]
    allowed_set = {d.lower() for d in allowed_domains}
    bad = [
        h for h in hosts
        if h.lower() not in allowed_set and h.split(":")[0].lower() not in allowed_set
    ]
    if bad:
        add(r, "J03", "FAIL", "前端直连第三方域名",
            f"发现 {sorted(set(bad))}；用 nginx 反代成同域或配跨域白名单，可用 --allow-domain 放行")
    else:
        add(r, "J03", "PASS", "未见跨域直连", "占位符 URL、localhost 与同域相对路径允许")

    # J04 危险构造
    danger = [k for k in ("eval(", "document.write", "new Function") if k in code]
    if danger:
        add(r, "J04", "FAIL", "存在危险构造", f"发现 {danger}，移除后再交付")
    else:
        add(r, "J04", "PASS", "无危险构造", "—")

    # J05 widgetname 精确大小写选择器风险
    if re.search(r"querySelector(?:All)?\s*\([^)]*\[\s*widgetname\s*[~|^$*]?=", code, re.I):
        add(r, "J05", "WARN", "widgetname 精确大小写选择器风险",
            "决策报表 DOM 中 widgetname 可能渲染为大写；改用 querySelectorAll('[widgetname]') 配合 toLowerCase() 并备兜底容器")
    else:
        add(r, "J05", "PASS", "未见 widgetname 大小写硬匹配", "—")

    # J06 / J07 需实机复核的接口标注
    reviewed = ("需实机复核" in raw) or ("F12" in raw)
    if "changeParameter" in raw and not reviewed:
        add(r, "J06", "WARN", "联动接口未标注复核",
            "changeParameter 命名空间需实机 F12 核实；调用成功 ≠ 图表真的刷新")
    else:
        add(r, "J06", "PASS", "联动接口标注", "—")

    if re.search(r"getChart\s*\(\s*\{", raw) and not reviewed:
        add(r, "J07", "WARN", "图表对象重载未标注复核", "getChart({...}) 形态需实机验证")
    else:
        add(r, "J07", "PASS", "图表接口标注", "—")

    # J08 事件类型标注
    if "事件类型" not in head:
        add(r, "J08", "WARN", "缺少事件类型标注", "文件头前 8 行需写「事件类型 + 位置」，便于粘贴到设计器")
    else:
        add(r, "J08", "PASS", "事件类型已标注", "—")

    # J09 调试代码
    if re.search(r"\bconsole\.log\b", code):
        add(r, "J09", "WARN", "遗留调试输出", "移除 console.log 或改为统一诊断开关")
    else:
        add(r, "J09", "PASS", "无调试输出", "—")

    # J10 公式栏语法混入 JS（使用去字符串后的代码，避免误报 FR.remoteEvaluate("=SUM(A1)")）
    if re.search(r"=\s*(SUM|SQL|IF|VALUE|FORMAT)\s*\(", code_no_str):
        add(r, "J10", "WARN", "疑似帆软公式混入 JS", "公式栏用 SUM/IF/SQL，JS 事件里用 FR.*，两套语法不可混用")
    else:
        add(r, "J10", "PASS", "未见公式混入", "—")

    return r


def render(path: Path, results) -> str:
    fail = [x for x in results if x[1] == "FAIL"]
    warn = [x for x in results if x[1] == "WARN"]
    lines = [
        "# JS 事件门禁报告",
        "",
        f"- 文件：`{path.name}`",
        f"- 结论：{'不可交付（存在 FAIL）' if fail else '可交付'}",
        f"- 统计：FAIL {len(fail)} / WARN {len(warn)} / PASS {len(results) - len(fail) - len(warn)}",
        "",
        "| 编号 | 级别 | 项目 | 说明 |",
        "|---|---|---|---|",
    ]
    for code, level, title, detail in results:
        safe_detail = detail.replace("|", "\\|")
        lines.append(f"| {code} | {level} | {title} | {safe_detail} |")
    lines += ["", "> WARN 不阻断交付；JS 语法未验证时必须写入交付说明。", ""]
    return "\n".join(lines)


def main() -> int:
    p = argparse.ArgumentParser(description="FineReport 前端 JS 事件门禁")
    p.add_argument("js_file")
    p.add_argument("--no-node", action="store_true", help="跳过 node --check（标注为未验证）")
    p.add_argument("--allow-domain", action="append", default=[], help="放行的域名，可重复")
    p.add_argument("--output", help="报告输出路径（.md）")
    args = p.parse_args()

    path = Path(args.js_file)
    if not path.is_file():
        print(f"[validate_js] 文件不存在或不可读：{path.name}", file=sys.stderr)
        return 2
    raw = path.read_text(encoding="utf-8-sig")
    results = check(raw, path, args.no_node, args.allow_domain)
    report = render(path, results)

    if args.output:
        with Path(args.output).open("w", encoding="utf-8", newline="\n") as f:
            f.write(report)
        print(f"[validate_js] 报告已写入 {args.output}")
    print(report)
    return 1 if any(x[1] == "FAIL" for x in results) else 0


if __name__ == "__main__":
    sys.exit(main())
