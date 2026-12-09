# FineReport JS 事件代码库（R3）

写 JS 前先读 `references/fr-api-facts.md` 核实签名。所有片段只在**浏览器预览页的 JS 事件**中运行；设计器公式栏用帆软公式，两套语法不能混用。

## 1. 五步流程

1. **判定模板类型**：cpt 用 `_g()` / `contentPane`；frm 里还可用 `this.options.form`。
2. **判定事件位置**：初始化后 / 编辑后 / 点击 / 状态改变 / 加载结束 / 超链 JS，以设计器「事件」下拉实际名称为准。
3. **选型联动方式**：见第 3 节决策树，原生图表与非原生图表路径完全不同。
4. **生成片段**：带注释、标注事件类型、控件名用占位符命名，可直接粘贴。
5. **跑门禁**：`python scripts/validate_js.py <JS文件>`，FAIL 修复重跑。

## 2. 可粘贴片段库

### 初始化后（参数面板：给日期控件设默认值）

```js
// 事件类型：初始化后 | 位置：参数面板
var w = _g().getParameterContainer().getWidgetByName("date_begin");
if (w && !w.getValue()) {
  var d = new Date();
  d.setDate(1);
  d.setMonth(d.getMonth() - 1);
  var ym = d.getFullYear() + "-" + ("0" + (d.getMonth() + 1)).slice(-2);
  w.setValue(ym + "-01");
}
```

### 编辑后（上级下拉联动下级参数）

```js
// 事件类型：编辑后 | 位置：控件 region
var region = _g().getWidgetByName("region").getValue();
var city = _g().getWidgetByName("city");
if (!city) { return; }
city.reset();
city.fireEvent("change");   // 触发下级数据字典按新参数重新取数
```

> 下级控件的「数据字典」必须引用同一参数名；模板参数名 = 数据集参数名 = 控件名，三处一致。

### 点击（提交前校验 + 确认提交）

```js
// 事件类型：点击 | 位置：按钮控件（cpt 填报）
var amt = _g().getWidgetByName("amount");
var v = parseFloat(amt.getValue());
if (isNaN(v) || v <= 0) {
  FR.Msg.toast("金额必须大于 0");
  return;
}
FR.Msg.confirm("提示", "确认提交？", function () {
  contentPane.verifyAndWriteReport();
});
```

frm 决策报表优先用按钮控件的「提交入库」事件，不硬套 `contentPane`。

### 状态改变（动态显隐）

```js
// 事件类型：状态改变 | 位置：复选框 show_detail
var flag = _g().getWidgetByName("show_detail").getValue();
var block = _g().getWidgetByName("detail_block");
if (block) { block.setVisible(String(flag) === "true" || String(flag) === "1"); }
```

### 加载结束（图表渲染后二次处理）

```js
// 事件类型：加载结束 | 位置：图表块 chart0
var chart = FR.Chart.WebUtils.getChart("chart0");
if (!chart) { return; }
var data = chart.getData();
if (!data || !data.length) { return; }
chart.setData(data);      // 必要时配合 _g().refreshAll()
```

> `FR.Chart.WebUtils.getChart` 的对象参数重载需实机复核，见 `fr-api-facts.md` 第 6 节。

### 超链 JS（单元格/图表钻取带参）

```js
// 事件类型：超链 JavaScript | 位置：单元格超级链接
var url = "http://<FR_SERVER>/webroot/decision/view/report?viewlet=detail.cpt&region="
        + encodeURIComponent(FR.remoteEvaluate("A1"));
FR.doHyperlinkByGet(url, {}, "_blank", "");
```

### DOM 容器兜底（决策报表 widgetname 大小写）

```js
// 决策报表 DOM 中 widgetname 可能被渲染成大写，查找需大小写不敏感并准备兜底
function findContainer(name) {
  var nodes = document.querySelectorAll('[widgetname]');
  for (var i = 0; i < nodes.length; i++) {
    var n = (nodes[i].getAttribute('widgetname') || '').toLowerCase();
    if (n === name.toLowerCase()) { return nodes[i]; }
  }
  return null;
}
```

## 3. 联动方案决策树

```
需要随参数刷新图表？
├─ 图表是原生图表（图表块 / 单元格图表）
│   └─ 资料记载 changeParameter('chart0', paraObj) 可局部刷新
│      → 命名空间需在 F12 核实；调用成功 ≠ 数据真的刷新，必须实机看结果
└─ 图表是非原生（Canvas 自绘 / ECharts / Label 控件）
    └─ 不响应 changeParameter
       → 整页重载带参数：URL 参数自动赋给同名控件并驱动数据集重算
       → 让图表数据在控件初始化时按新参数重新注入
       → 禁止依赖 JS 读隐藏块展开单元格（时机 / 大小写 / invisible 三重不可靠）
```

整页重载片段：

```js
// 事件类型：状态改变 | 位置：参数控件（非原生图表联动）
var region = encodeURIComponent(_g().getWidgetByName("region").getValue());
var url = window.location.pathname
        + "?viewlet=" + encodeURIComponent("<TEMPLATE_PATH>")
        + "&region=" + region;
window.location.href = url;
```

替换 `<TEMPLATE_PATH>` 为真实模板路径；URL 参数名必须与模板参数/控件名完全一致。

## 4. 现象 → 原因 → 验证 → 修复

| 现象 | 可能原因 | 验证方法 | 修复 |
|---|---|---|---|
| `FR is not defined` / `_g is not defined` | 在设计器公式栏或数据集 SQL 里写了前端 JS | 看代码所在位置 | 单元格算数改用 `SUM/IF/SQL` 公式；交互逻辑移到 JS 事件 |
| 控件取值报 `null` | 控件名不一致或事件早于控件初始化 | F12 打印 `_g().getWidgetByName(name)` | 核对控件名大小写；默认赋值放「初始化后」 |
| 容器查找失败 | DOM 中 `widgetname` 被渲染成大写 | F12 查看元素属性 | 用 `getAttribute('widgetname').toLowerCase()` 并备兜底容器 |
| `changeParameter` 成功但图表不变 | 图表已换成 Label / Canvas | 看图表块类型 | 改整页重载带参数；不要把「调用成功」当「刷新成功」 |
| 前端图表区域空白 | 容器定位失败 / 外部库 404 / 脚本中途异常 / 双轴数值映射冲突 | 分段设诊断标记 | 逐段定位取数、建容器、绘制；外链资源改同域或零依赖 |
| 切换节点/下拉后不联动 | 参数三处不一致或漏了重载 | 看 URL 参数与数据集参数 | 统一参数名；非原生图表走整页重载 |
| `Access-Control-Allow-Origin` 报错 | 前端直调第三方域名 | F12 网络面板 | nginx 反代成同域 / 决策平台跨域白名单 |
| 数据集有数据但页面空 | `${param}` 为空返回空集 / 父子格错乱 | 设计器数据集预览 | 参数默认值 + SQL 空值兜底；明细格上父格设「无」 |
| 401 / 403 | token 过期或账号无导出权限 | 重取 token 试一次 | 重取 token；决策平台配最小权限模板 |
| 预览很慢 | 返回行数过大、单元格过多 | 看数据集返回行数 | 加时间/组织过滤、行式引擎、分页 |

## 5. 门禁对照（`scripts/validate_js.py`）

| 编号 | 检查 | 级别 |
|---|---|---|
| J01 | `node --check` 语法检查（node 不可用时标记未验证） | FAIL |
| J02 | 真实 IP / 凭据关键字 / 本机绝对路径 | FAIL |
| J03 | 前端直连第三方域名（跨域） | FAIL |
| J04 | `eval` / `document.write` / `new Function` | FAIL |
| J05 | `querySelector` / `querySelectorAll` 精确匹配 `[widgetname=...]` 大小写 | WARN |
| J06 | 使用 `changeParameter` 未标注需实机核实命名空间 | WARN |
| J07 | 使用 `getChart({...})` 对象重载未标注需实机复核 | WARN |
| J08 | 文件头缺「事件类型」标注 | WARN |
| J09 | 遗留 `console.log` / 调试代码 | WARN |
| J10 | 疑似把帆软公式（`=SUM(` / `=SQL(`）写进 JS | WARN |

## 6. 交付规范

- 每个片段首行注释写「事件类型 + 位置」，让用户知道粘到哪里。
- 标注 FineReport 版本（默认 11.x，10/11.5 提示差异）。
- 标注需实机复核的接口，附 F12 验证方法。
- 用 `<FR_SERVER>` / `<TEMPLATE_PATH>` 占位，不写真实地址与账号。
- 主动提示四类异常：空数据、参数为空、跨域、控件名大小写。
- 交付前跑门禁；`node` 不可用时用 `--no-node` 并在交付说明中标注「JS 语法项未验证」。
