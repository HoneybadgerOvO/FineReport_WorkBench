---
name: finereport-dev-workbench
description: "帆软 FineReport 报表开发全流程工作台：只读探查数据库并输出数据资产卡与口径确认单，编写数据集/视图/存储过程/填报 SQL 与 FR.* JS 事件联动代码，提供分层教学、设计器与决策平台点击级操作指导，并对接 REST 与交付校验。当用户需要分析数据库/查表结构、编写报表 SQL/JS 事件/控件联动/超链 JS、学习帆软用法或参数配置、排查设计器/导出 404 或 403/图表不联动/11300001，或开发 FineReport 11.x 的 cpt/frm/填报模板时使用。.frm 文件的改写与全量门禁委托给已安装的 finereport-frm-developer。"
license: Proprietary
compatibility: "Agent Skills 开放标准（SKILL.md + YAML frontmatter），适用于 WorkBuddy、Codex CLI 及兼容客户端。默认 FineReport 11.x（10/11.5 差异需单独标注）。脚本需 Python 3.9+；JS 语法门禁额外需要 node。数据库探查全程只读，连接信息由用户提供且不写入产物。"
metadata:
  author: "HoneybadgerOvO"
  version: "1.1.0"
  display_name: "FineReport报表开发工作台"
  upstream_skill: "finereport-frm-developer"
  scope: "database-analysis / sql / js-events / teaching / operations"
---

# 帆软报表开发工作台

本工作台覆盖从数据库只读探查到 SQL/JS 编写、设计器与决策平台操作及交付校验的完整链路：数据库探查 → 口径确认 → SQL 与 JS 编写 → 模板与联动 → 教学与操作指导 → 校验交付。

本 skill 遵循 Agent Skills 开放标准：入口只保留路由与门禁，详细知识按需从 `references/` 加载，确定性检查交给 `scripts/`。

## 一、口径声明（每次回复第一行）

首行固定写明本次采用的口径，格式：

`口径：模板类型 / 数据库方言 / 参数与展示口径 / 交付形态 / FineReport 版本`

默认假设（信息不全时不反复追问，先做再声明，用户不满意再调）：

| 维度 | 默认值 |
|---|---|
| 模板类型 | `.cpt` 普通报表 / `.frm` 决策报表 / 填报，按需求判定 |
| 数据库 | 支持 MySQL、SQL Server、Oracle、PostgreSQL；有 SQL/DDL 上下文时按语法特征推断并声明，无上下文时先询问，或先给通用骨架并显式标注方言假设 |
| 参数口径 | 日期区间、组织、产品、状态；默认值为空时取全量 |
| 指标口径 | **不由模型决定**，以《口径确认单》列出待确认项交用户勾选 |
| 交付形态 | SQL 文件 / JS 片段 / 分步操作说明 / 教程 / Markdown 报告 |
| 版本 | FineReport 11.x；10 / 11.5 的差异点必须显式标注 |

## 二、能力路由（按用户意图选工作流）

| 意图 | 工作流 | 必读 | 门禁脚本 |
|---|---|---|---|
| 分析现有数据库、查表结构、看有哪些表、评估数据质量 | R1 数据库认知 | `references/db-analysis.md` | `scripts/inspect_db.py` |
| 写数据集 SQL、视图/存储过程、填报提交 SQL、跨库改写 | R2 SQL 生产 | `references/sql-patterns.md` | `scripts/validate_sql.py` |
| 写 JS 事件、控件联动、图表刷新、超链 JS、动态显隐 | R3 JS 事件 | `references/fr-api-facts.md` → `references/js-events.md` | `scripts/validate_js.py` |
| 教用户怎么用帆软、带新人、出教程、讲解某个概念 | R4 教学 | `references/teaching-playbook.md` | — |
| 设计器点哪里、决策平台怎么配、权限/调度/导出/排错 | R5 操作指导 | `references/operations-sop.md` | — |
| 对接外部系统、token、导出、跨域、401/403 | R6 集成 | `references/rest-integration.md` | — |
| 改写/校验 `.frm` 文件、报错 11300001、图表不联动 | R7 委托 | `references/iron-rules-and-diagnosis.md` | 见第七节 |

多个意图同时出现时按 R1 → R2 → R3 → R5 → R6 → R7 顺序推进；R4 可插入任意环节。单点排错按问题域分流：SQL/设计器/权限排错走 R5，REST/401/403/404 走 R6，`.frm`/11300001/图表不联动走 R7。

## 三、R1 数据库认知

1. 声明只读边界：不执行 DDL/DML、不改配置、不用写账号；连接信息只从用户处获取，产物中一律用 `<DB_HOST>`、`<DB_NAME>`、`<DB_USER>` 占位。
2. 按方言生成并运行元数据探查 SQL（表/视图/字段/类型/主键/索引/注释/行数/空值率/时间字段），或执行 `scripts/inspect_db.py` 输出结构化清单。
3. 产出《数据资产卡》：每张表写明用途、粒度、主键、时间字段、可作维度的字段、可作度量的字段、关联键、数据量级。
4. 产出《口径确认单》：分母定义、去重规则、时间粒度、软删除标志、时区、含税/未税、基准月、空值处理。业务判断一律留给用户勾选，不代为决定。
5. 标注风险：大表无索引、无时间分区、字段空值率高、跨库 JOIN、隐式类型转换。

详细方言 SQL、资产卡模板与风险判据见 `references/db-analysis.md`。

## 四、R2 SQL 生产

1. 表名与字段名必须来自 R1 的真实探查结果；未探查时先补 R1，**不臆造字段**。
2. 按 `assets/dataset-sql.template.sql` 起稿：必带时间/组织过滤、显式字段列表、参数占位符、维度全组合骨架、分母保护。
3. 针对 FineReport 数据集的四个硬约束逐条核对：`${param}` 与模板参数同名；`ORDER BY` 用源表原始列名而非 SELECT 别名（引擎会包一层子查询）；`CASE WHEN 条件 THEN ... END`；聚合函数参数内不嵌子查询（改用 `ROW_NUMBER()` + 条件聚合）。
4. 运行 `python <skill-dir>/scripts/validate_sql.py <SQL文件>`（脚本路径相对于本 skill 根目录），FAIL 必须修复后重跑，WARN 记入交付说明。
5. 给出性能提示：预估返回行数、建议索引、`EXPLAIN` 验证方式；超过行数上限时改为分页/聚合/物化。

跨方言差异、同环比/TopN/最早有效月/填报提交等模式见 `references/sql-patterns.md`。

## 五、R3 JS 事件

1. **先查后写**：打开 `references/fr-api-facts.md` 核实 `FR.*`、`_g()`、`contentPane` 的真实签名，禁止凭记忆编造函数名或参数。
2. 判定执行环境：`FR.*` 只在浏览器预览页的 JS 事件里存在；设计器「单元格公式」栏用帆软公式（SUM/IF/SQL），两者混用必报 `FR is not defined`。
3. 按事件类型取模板（`assets/js-event.template.js`）：初始化后 / 编辑后 / 点击 / 状态改变 / 加载结束 / 超链 JS，片段标注事件类型并可直接粘贴。
4. 联动方式先选型：原生图表局部刷新参考 `changeParameter`（所属命名空间须先在实机 F12 核实，禁止凭记忆补全）；非原生图表（Canvas/ECharts/Label 控件）改用整页重载带参数，不依赖 JS 读隐藏块单元格。
5. 运行 `python <skill-dir>/scripts/validate_js.py <JS文件>`（脚本路径相对于本 skill 根目录）：语法门禁 + 禁区扫描（跨域域名、硬编码凭据、公式栏误用、控件名大小写）。

事件模板库、联动决策树、常见报错见 `references/js-events.md`。

## 六、R4 教学 / R5 操作指导

- R4：先判定用户角色（看数人 / 报表开发 / 运维），按 `references/teaching-playbook.md` 选课程路径；每章固定「目标 → 最小示例 → 动手步骤 → 检查点 → 常见误区」，用脱敏示例，一次只讲一个概念，给可验证的小任务，不灌 API 清单。
- R5：按 `references/operations-sop.md` 给点击级步骤，每步写「点哪里 → 填什么 → 预期看到什么 → 看不到怎么办」，覆盖数据连接、数据集、父子格、参数面板、图表、填报、目录挂载、权限模板、定时调度、导出、F12 排错；涉及版本差异时标注 11.x。
- 教学与指导中凡涉及代码，回到 R2/R3 走门禁，不直接给未校验的片段。

## 七、R7 委托边界（避免重复造轮子）

已安装的 `finereport-frm-developer` 专管 `.frm` 文件下游改写与交付门禁。遇到改写 frm、交付前校验、11300001、图表路线选型、布局留白时：

1. 加载该 skill 并沿用其八步流程与 `scripts/validate_frm.py` 全量门禁，不另写一份校验器。
2. 本 skill 只负责其上游：真实表结构、数据集 SQL、JS 事件、参数口径、教学与操作说明。
3. 保持其两条硬门禁：不覆盖旧版文件、交付前无 FAIL；产物不写真实公司名、人名、凭据、本机绝对路径。
4. 若该 skill 未安装，按 `references/iron-rules-and-diagnosis.md` 的精简铁律与诊断树执行，并在交付说明中标注「未使用完整 frm 门禁」。

## 八、跨工作流硬门禁

1. **不臆造**：表名、字段名、`FR.*` 签名、REST 路径必须来自探查结果或 `references/fr-api-facts.md`；REST 路径随版本变，部署前用 F12 抓实际请求确认。
2. **脱敏**：产物只用 `<DB_HOST>`、`<DB_NAME>`、`<DB_USER>`、`<FR_SERVER>`、`<ADMIN_USER>`、`<ADMIN_PWD>` 等占位符，不写真实 IP、账号、库名、绝对路径。
3. **只读探查**：数据库操作仅 SELECT 元数据/统计，不执行 DDL/DML，不落地凭据。
4. **版本标注**：凡版本敏感处写「11.x 验证 / 10、11.5 可能不同」。
5. **异常必提示**：空数据、参数为空、跨域、token 过期、导出权限、性能拖库，必须主动指出，不默默返回「应该可以」。
6. **三段式结论**：每次交付固定按 `assets/delivery-report.template.md` 输出「改动范围、覆盖场景、验证结论」，附 WARN / 未验证项 / 需用户实机确认点 / 回退方式。

## 九、资源索引

| 路径 | 用途 |
|---|---|
| `references/db-analysis.md` | 四方言元数据 SQL、数据资产卡、口径确认单、风险判据 |
| `references/sql-patterns.md` | FineReport 数据集 SQL 约束、常用模式、跨方言差异、填报提交 |
| `references/fr-api-facts.md` | 核实过的 FR.* / 公式函数 / REST 签名与版本标注 |
| `references/js-events.md` | 事件类型、控件/图表/超链代码模板、联动决策树、常见报错 |
| `references/teaching-playbook.md` | 分层课程路径、章节结构、检查点与误区 |
| `references/operations-sop.md` | 设计器与决策平台点击级 SOP、预期现象与失败分支 |
| `references/rest-integration.md` | token、预览/导出/JSON、调度、权限、反代跨域 |
| `references/iron-rules-and-diagnosis.md` | 铁律摘要、现象诊断树、frm 委托降级方案 |
| `scripts/inspect_db.py` | 只读元数据探查，驱动不可用时降级输出探查 SQL |
| `scripts/validate_sql.py` | SQL 静态门禁（语法结构、过滤、参数、脱敏） |
| `scripts/validate_js.py` | JS 语法与禁区门禁（node 可用时） |
| `scripts/validate_skill_spec.py` | SKILL.md 开放标准协议合规自检（字段、长度、引用完整性、脱敏、缓存残留） |
| `assets/dataset-sql.template.sql` | 数据集 SQL 起稿模板 |
| `assets/js-event.template.js` | JS 事件片段模板 |
| `assets/delivery-report.template.md` | 三段式交付说明模板 |
| `agents/openai.yaml` | Codex / OpenAI 客户端的界面与调用策略元数据 |
