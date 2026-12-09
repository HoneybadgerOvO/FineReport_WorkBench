# 已核实的 FineReport API 事实清单

**使用规则**：编写任何 `FR.*` 代码、公式函数或 REST 路径前，先在本文件核对签名；未收录接口一律标注「需实机复核」，不得凭记忆补全函数名、参数顺序或路径。

- 参考来源：FineReport 11.x 接口文档（对应 `fanruan` 技能的 `js-api-guide.md` / `template-dev-guide.md` / `http-api-guide.md` / `faq.md`）以及 `finereport-frm-developer` 的诊断树与铁律。
- 适用版本：**11.x 为主**。10 / 11.5 的 REST 路径、事件名、API 命名空间可能不同，跨版本必须显式提示并用浏览器 F12 抓实际请求确认。
- 涉及关键接口时，可同步复核上游 `fanruan` 技能 `references/` 下的原始文档，并在目标环境实机确认。

## 1. 环境与语法边界（最高优先级）

- `FR`、`_g()`、`contentPane`、`this.options.form` 只在**浏览器预览页的 JS 事件**里存在。
- 设计器「单元格公式」栏用的是**帆软公式函数**（`SUM` / `IF` / `SQL` ...），不是 JS；在那里写 `FR.*` 会报 `FR is not defined` / `_g is not defined`。
- 数据集 SQL 里也不存在这些前端对象。

## 2. 全局对象

| 对象 | 说明 | 场景 |
|---|---|---|
| `FR` | 前端全局命名空间（消息框、图表工具、ajax、远程计算） | 所有前端 JS |
| `_g()` | 当前报表实例（模板/表单通用入口） | 取控件、提交参数、刷新 |
| `contentPane` | cpt 普通报表单元格容器 | 取/设单元格值（仅 cpt） |
| `this.options.form` | frm 决策报表表单对象 | frm 内取控件 |

## 3. FR.Msg（已核实）

```js
FR.Msg.alert("标题", "内容");
FR.Msg.info("标题", "内容");
FR.Msg.confirm("标题", "确定删除？", function () { /* ... */ });
FR.Msg.prompt("标题", "请输入", function (v) { /* ... */ });
FR.Msg.toast("保存成功");
```

## 4. 控件操作（已核实）

```js
var w = _g().getWidgetByName("region");      // 按控件名，cpt/frm 通用
var w = _g().getWidgetByCell("A1");          // 按单元格位置（cpt）
var w = this.options.form.getWidgetByName("date_begin");  // frm 事件内

w.getValue();
w.setValue("华东");       // 触发 change 事件
w.setVisible(true);
w.setEnable(false);
w.reset();
w.fireEvent("change");
```

## 5. 参数面板与 cpt 单元格（已核实）

```js
var p = _g().getParameterContainer().getWidgetByName("p_date");
_g().parameterCommit();                       // 相当于点「查询」

contentPane.getCellValue(0, 0, 0);            // sheet, col, row（0 基）
contentPane.setCellValue(0, 0, 0, "新值");
contentPane.getCurrentIndex();
contentPane.verifyAndWriteReport();           // 填报校验并提交
```

## 6. 图表 API（已核实）

```js
var chart = FR.Chart.WebUtils.getChart("chart0");        // 按图表块名/图表 ID
var chart = FR.Chart.WebUtils.getChartByCell("A1");     // 按单元格图表
var data  = chart.getData();
chart.setData(newData);

// 资料中另记载按数据集取数的形态，使用前须实机复核该重载是否存在
var ds = FR.Chart.WebUtils.getChart({ datasetName: "ds1", fields: ["region", "amount"] });
```

- 动态刷新后必要时调用 `_g().refreshAll()`（见 faq 第 9 条）。
- **需实机复核**：`getChart` 的对象参数重载、返回值形态在不同 11.x 小版本可能有差异，先在 F12 控制台验证。

## 7. 图表联动（来源：frm 诊断树，需实机复核命名空间）

- 原生图表局部刷新：资料记载 `changeParameter('chart0', paraObj)` 可用。
- 非原生图表（Canvas / ECharts / Label 控件）**不响应** `changeParameter`；调用成功不等于数据真的刷新。
- 非原生图表的可靠联动是**整页重载带参数**：URL 带参数重载，让引擎重算数据集并在控件初始化时重新注入公式参数。
- 不要依赖 JS 读隐藏块展开单元格做联动：时机、widgetname 大小写、invisible 三重不可靠。
- `changeParameter` 所属命名空间在现有资料中未完整记载，写入代码前须在实机 F12 中核实，不得凭记忆补成 `FR.Chart.WebUtils.changeParameter(...)`。

## 8. 服务端公式与 AJAX（已核实）

```js
var sum   = FR.remoteEvaluate("=SUM(A1)");                    // 返回字符串
var v     = FR.remoteEvaluate('=SQL("db","SELECT name FROM t WHERE id=1",1,1)');
var total = parseFloat(FR.remoteEvaluate("=B2*C2"));         // 需数字要 parseFloat

FR.ajax({
  url: "/webroot/decision/...",        // 同域相对路径，避免跨域
  type: "POST",
  dataType: "json",
  data: JSON.stringify({ a: 1 }),
  success: function (res) { FR.Msg.toast("OK"); },
  error: function () { FR.Msg.alert("错误", "请求失败"); }
});
// 或 jQuery（FR 内置 $）
$.ajax({ url: "...", success: function (d) { /* 处理响应 d */ } });
```

跨域处理：前端 JS 直调第三方域名会被 CORS 拦截，用 nginx 反向代理成同域路径，或在决策平台配跨域白名单；不要直接写第三方域名 URL。

## 9. 超链 JS（已核实）

```js
var url = "http://<FR_SERVER>/webroot/decision/view/report?viewlet=detail.cpt&region="
        + encodeURIComponent(FR.remoteEvaluate("A1"));
FR.doHyperlinkByGet(url, {}, "_blank", "");
```

## 10. 事件类型（把 JS 粘在哪里）

| 事件 | 位置 | 典型用途 |
|---|---|---|
| 初始化后 | 模板 / 控件 / 参数面板 | 默认赋值、首次加载取数 |
| 点击 | 按钮 / 超级链接 | 提交、弹窗、跳转 |
| 编辑后 / 编辑结束 | 文本 / 下拉控件 | 联动下级参数、校验 |
| 状态改变 | 下拉 / 复选 | 级联刷新 |
| 加载结束 | 图表 / 报表块 | 渲染后二次处理 |

11.x 部分事件名微调，以设计器「事件」下拉列表实际名称为准。

## 11. 帆软公式函数（设计器公式栏，非 JS）

| 函数 | 用途 |
|---|---|
| `SUM(A1)` / `COUNT()` | 聚合 |
| `IF(条件, 真, 假)` | 条件 |
| `SWITCH(值, 情况1, 结果1, ...)` | 多分支 |
| `MAP(键, 数组/数据集)` | 键值映射 |
| `VALUE("ds", col, keycol, key)` | 跨数据集取数 |
| `SQL("连接名", "select ...", 列序1, 列序2...)` | 直接查库 |
| `GREPARRAY` / `ARRAY` | 数组处理 |
| `FORMAT(数值, "0.00%")` | 格式化 |

## 12. 决策平台 REST（11.x 常用形态，部署前 F12 抓实际请求）

```http
POST <FR_SERVER>/webroot/decision/token/login
Content-Type: application/json

{"username":"<ADMIN_USER>","password":"<ADMIN_PWD>","decrypt":true,"validity":-1}
```

返回 `data.access_token`、`expires_in`。`validity` 为有效期（秒），`-1` 表示长期（部分版本支持）；长任务必须设计重取/刷新逻辑。

```http
GET <FR_SERVER>/webroot/decision/view/report?viewlet=Sales/Dashboard.cpt&access_token=<TOKEN>
GET <FR_SERVER>/webroot/decision/view/report?viewlet=detail.cpt&region=华东&format=pdf&access_token=<TOKEN>
```

| `format` | 含义 |
|---|---|
| （不填） | 网页预览 |
| `excel` / `excel_stream` | Excel |
| `pdf` / `word` | PDF / Word |
| `image` / `png` | 图片 |
| `json` | 报表数据 JSON（外部系统消费） |

- `Authorization: Bearer <TOKEN>` 请求头在部分接口可用。
- 调度 API（`/webroot/decision/schedule/...`）子路径版本差异大，优先在决策平台界面配置 + 结果文件输出，外部系统读文件。
- 401/403：token 过期重取；确认账号在决策平台有该报表的查看/导出权限；用独立服务账号配最小权限模板。
- 404：REST 路径版本差异或权限模板未开放导出/打印。

## 13. 禁止清单

- 禁止臆造未在本文件出现的 `FR.*` 函数名、参数顺序、回调签名。
- 禁止把 `FR.*` 写进单元格公式栏或数据集 SQL。
- 禁止硬编码真实 `<FR_SERVER>`、账号、密码、库名、本机绝对路径；一律用占位符。
- 禁止在前端 JS 直接 `$.ajax` 第三方域名。
- 禁止把「需实机复核」的接口当作已验证事实写进交付代码；必须标注并给出 F12 验证方法。
