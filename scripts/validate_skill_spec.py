#!/usr/bin/env python3
"""Agent Skills 开放标准（OpenAI Codex / agentskills.io 的 SKILL.md 协议）合规自检。

用法：python scripts/validate_skill_spec.py [skill-dir]
不传路径时，默认检查本脚本所在目录的上一级（skill 根目录）。
退出码：存在 FAIL 返回 1，否则 0。

检查项：
  P01 SKILL.md 存在且含合法 YAML frontmatter
  P02 name：必填、小写字母/数字/连字符、≤64 字符、与目录名一致
  P03 description：必填、≤1024 字符、包含「何时使用」的触发语义
  P04 可选字段：compatibility ≤500 字符；metadata 为映射；allowed-tools 为字符串
  P05 渐进式披露：SKILL.md 正文 < 5000 词，详细内容下沉到 references/
  P06 目录结构：可选资源目录存在，且无初始化示例文件残留
  P07 SKILL.md 引用的本 skill 资源路径全部存在
  P08 交付脱敏：Markdown 产物不含真实 IP 与本机绝对路径
"""
from __future__ import annotations

import re
import sys
from pathlib import Path

if hasattr(sys.stdout, "reconfigure"):
    sys.stdout.reconfigure(encoding="utf-8")

# 委托给其它已安装 skill 的外部脚本，不属于本 skill 的资源
EXTERNAL_REFS = {"scripts/validate_frm.py"}
SAMPLE_FILES = {"example.py", "example_asset.txt", "api_reference.md"}
STANDARD_TOP_KEYS = {"name", "description", "license", "compatibility", "metadata", "allowed-tools"}
NAME_RE = re.compile(r"^[a-z0-9]+(?:-[a-z0-9]+)*$")
REF_RE = re.compile(r"\b((?:references|scripts|assets|agents)/[A-Za-z0-9_][A-Za-z0-9_.\-/]*)")


def parse_frontmatter(text: str):
    m = re.match(r"^---[ \t]*\n(.*?)\n---[ \t]*\n", text, re.S)
    if not m:
        return None, {}, text
    fields: dict[str, str] = {}
    meta_fields: dict[str, str] = {}
    in_meta = False
    for line in m.group(1).splitlines():
        mm = re.match(r"^([A-Za-z_][\w-]*):[ \t]*(.*)$", line)
        if mm:
            key, val = mm.group(1), mm.group(2).strip()
            fields[key] = val
            in_meta = (key == "metadata" and not val)
        elif in_meta:
            sub = re.match(r"^[ \t]+([A-Za-z_][\w-]*):[ \t]*(.*)$", line)
            if sub:
                meta_fields[sub.group(1)] = sub.group(2).strip()
    return fields, meta_fields, text[m.end():]


def unquote(v: str) -> str:
    if len(v) >= 2 and v[0] == v[-1] and v[0] in ("\"", "'"):
        return v[1:-1]
    return v


def main() -> int:
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent
    results: list[tuple[str, str, str, str]] = []

    def add(code, level, title, detail):
        results.append((code, level, title, detail))

    skill_md = root / "SKILL.md"
    if not skill_md.is_file():
        print(f"[skill-spec] 缺少 SKILL.md：{root}", file=sys.stderr)
        return 2
    text = skill_md.read_text(encoding="utf-8-sig")
    fields, meta_fields, body = parse_frontmatter(text)

    # P01
    if fields is None:
        add("P01", "FAIL", "frontmatter 缺失", "SKILL.md 必须以 --- 包裹的 YAML frontmatter 开头")
        fields = {}
    else:
        add("P01", "PASS", "frontmatter 合法", f"字段：{', '.join(sorted(fields))}")

    # P02
    name = unquote(fields.get("name", ""))
    if not name:
        add("P02", "FAIL", "name 缺失", "必填字段")
    elif not NAME_RE.match(name) or len(name) > 64:
        add("P02", "FAIL", "name 不符合规范", "仅小写字母/数字/连字符，不以连字符开头结尾，≤64 字符")
    elif name != root.name:
        add("P02", "FAIL", "name 与目录名不一致", f"name={name}，目录={root.name}")
    else:
        add("P02", "PASS", "name 合规", name)

    # P03
    desc = unquote(fields.get("description", ""))
    if not desc:
        add("P03", "FAIL", "description 缺失", "必填字段")
    elif len(desc) > 1024:
        add("P03", "FAIL", "description 超长", f"{len(desc)} 字符 > 1024")
    elif not re.search(r"(使用|when|use|Use|触发|适用于)", desc):
        add("P03", "WARN", "description 缺少触发语义", "应写明「做什么 + 何时使用」")
    else:
        add("P03", "PASS", "description 合规", f"{len(desc)} 字符，含触发条件")

    # P04
    compat = unquote(fields.get("compatibility", ""))
    extra_keys = sorted(set(fields) - STANDARD_TOP_KEYS)
    if compat and len(compat) > 500:
        add("P04", "FAIL", "compatibility 超长", f"{len(compat)} 字符 > 500")
    elif "metadata" in fields and not meta_fields and not fields["metadata"].strip():
        add("P04", "WARN", "metadata 为空", "建议补充 author / version 等键值或移除空块")
    elif extra_keys:
        add("P04", "WARN", "存在非标准顶层字段", f"字段 {extra_keys} 建议移入 metadata 下")
    else:
        meta_note = f"，metadata 含 {len(meta_fields)} 项" if meta_fields else ""
        add("P04", "PASS", "可选字段合规", f"compatibility {len(compat)} 字符{meta_note}")

    # P05（中文按字数、英文/数字按词数估算，避免无空格文本漏算）
    cjk_chars = len(re.findall(r"[\u4e00-\u9fff]", body))
    ascii_words = len(re.findall(r"[A-Za-z0-9_]+", re.sub(r"[\u4e00-\u9fff]", " ", body)))
    words = cjk_chars + ascii_words
    if words >= 5000:
        add("P05", "FAIL", "SKILL.md 正文过长", f"约 {words} 词（中文 {cjk_chars} 字 + 英文/数字词 {ascii_words}）≥ 5000，详细内容应下沉到 references/")
    else:
        add("P05", "PASS", "渐进式披露", f"正文约 {words} 词（中文 {cjk_chars} 字 + 英文/数字词 {ascii_words}）< 5000")

    # P06
    leftovers = [str(p.relative_to(root)) for p in root.rglob("*") if p.name in SAMPLE_FILES]
    pycache = [str(p.relative_to(root)) for p in root.rglob("__pycache__")]
    if leftovers or pycache:
        add("P06", "FAIL", "存在残留文件", f"示例文件={leftovers}；缓存目录={pycache}")
    else:
        add("P06", "PASS", "目录结构干净", "无初始化示例与 __pycache__ 残留")

    # P07
    refs = sorted(set(REF_RE.findall(text)) - EXTERNAL_REFS)
    missing = [r for r in refs if not (root / r).exists()]
    if missing:
        add("P07", "FAIL", "资源引用失效", f"缺失：{missing}")
    else:
        add("P07", "PASS", "资源引用完整", f"已核对 {len(refs)} 个引用")

    # P08
    leaks = []
    for md in root.rglob("*.md"):
        content = md.read_text(encoding="utf-8-sig")
        if re.search(r"\b(?:\d{1,3}\.){3}\d{1,3}\b", content):
            leaks.append(f"{md.name}: 疑似真实 IP")
        if re.search(r"[A-Za-z]:\\Users|/Users/[a-z]", content):
            leaks.append(f"{md.name}: 本机绝对路径")
    if leaks:
        add("P08", "FAIL", "产物脱敏失败", "；".join(leaks[:5]))
    else:
        add("P08", "PASS", "产物已脱敏", "Markdown 文件未发现真实 IP 与本机绝对路径")

    fail = [x for x in results if x[1] == "FAIL"]
    warn = [x for x in results if x[1] == "WARN"]
    print(f"# Skill 协议合规自检：{root.name}")
    print(f"结论：{'不合规' if fail else '合规'} | FAIL {len(fail)} / WARN {len(warn)} / PASS {len(results) - len(fail) - len(warn)}\n")
    print("| 编号 | 级别 | 项目 | 说明 |")
    print("|---|---|---|---|")
    for code, level, title, detail in results:
        safe_detail = detail.replace("|", "\\|")
        print(f"| {code} | {level} | {title} | {safe_detail} |")
    return 1 if fail else 0


if __name__ == "__main__":
    sys.exit(main())
