// 事件类型：初始化后 | 位置：参数面板 | 版本：FineReport 11.x
// 使用说明：把本片段粘到设计器「初始化后」事件；控件名替换为实际控件名。
// 需实机复核：涉及 FR.* 接口时，先在浏览器预览页 F12 控制台验证签名与命名空间；
// 设计器「单元格公式」栏不支持 FR.*，那里只能用帆软公式函数。
// 脱敏：服务器地址一律用 <FR_SERVER> 占位，不写真实 IP、账号、本机路径。
// 其他事件类型：编辑后 / 点击 / 状态改变 / 加载结束 / 超链 JavaScript，见 references/js-events.md。

(function () {
  var container = _g().getParameterContainer();
  var w = container ? container.getWidgetByName("date_begin") : null;
  if (!w || w.getValue()) { return; }

  var d = new Date();
  d.setDate(1);
  d.setMonth(d.getMonth() - 1);
  var ym = d.getFullYear() + "-" + ("0" + (d.getMonth() + 1)).slice(-2);
  w.setValue(ym + "-01");
})();
