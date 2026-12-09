# 决策平台 REST 集成（R6）

适用 FineReport **11.x 常用形态**。所有 REST 路径随版本（10 / 11 / 11.5）变化，部署到目标环境前用浏览器 F12 抓一次成功请求，以抓到的 URL 与参数为准。

## 1. 鉴权与 token 生命周期

```http
POST <FR_SERVER>/webroot/decision/token/login
Content-Type: application/json

{"username":"<ADMIN_USER>","password":"<ADMIN_PWD>","decrypt":true,"validity":-1}
```

响应 `data.access_token`、`data.expires_in`。

- `validity` 单位为秒；`-1` 表示长期（部分版本支持），否则按秒到期。
- 长任务必须实现**重取/刷新**，不硬编码一次性 token。
- 用独立服务账号（非 admin），在决策平台配最小权限模板。
- 401/403 时重取一次 token 再试；仍失败则检查权限模板，不要循环重试。

## 2. Python 客户端（带缓存与过期重取）

```python
# 依赖：pip install requests
# 凭据从环境变量读取，不写入源码与产物
import os
import time
import requests

BASE = os.environ.get("FR_SERVER", "<FR_SERVER>")   # 例如 https://fr.example.com
USER = os.environ.get("FR_USER", "<ADMIN_USER>")
PWD = os.environ.get("FR_PWD", "<ADMIN_PWD>")


class FRClient:
    def __init__(self, base_url, username, password, verify_ssl=True):
        self.base = base_url.rstrip("/")
        self.username = username
        self.password = password
        self.verify_ssl = verify_ssl   # 自签证书仅在受控内网临时设 False，生产应配 CA
        self.session = requests.Session()
        self.token = None
        self.expire_at = 0.0

    def _login(self):
        r = self.session.post(
            self.base + "/webroot/decision/token/login",
            json={"username": self.username, "password": self.password,
                  "decrypt": True, "validity": -1},
            timeout=15, verify=self.verify_ssl,
        )
        r.raise_for_status()
        data = r.json()["data"]
        self.token = data["access_token"]
        # 提前 60 秒过期，避免边界失效
        self.expire_at = time.time() + int(data.get("expires_in", 7200)) - 60

    def _ensure_token(self):
        if not self.token or time.time() >= self.expire_at:
            self._login()

    def export(self, viewlet, fmt="excel", params=None, out_path="report.xlsx"):
        self._ensure_token()
        q = {"viewlet": viewlet, "format": fmt, "access_token": self.token}
        q.update(params or {})
        url = self.base + "/webroot/decision/view/report"
        r = self.session.get(url, params=q, timeout=120, verify=self.verify_ssl)
        if r.status_code in (401, 403):
            self._login()                      # 仅重试一次
            q["access_token"] = self.token
            r = self.session.get(url, params=q, timeout=120, verify=self.verify_ssl)
        r.raise_for_status()
        with open(out_path, "wb") as f:
            f.write(r.content)
        return out_path


if __name__ == "__main__":
    client = FRClient(BASE, USER, PWD)
    client.export("Sales/Dashboard.cpt", "excel",
                  {"region": "华东", "date": "2026-09-01"}, "dashboard.xlsx")
```

## 3. curl 快速验证

```bash
TOKEN=$(curl -s -X POST "<FR_SERVER>/webroot/decision/token/login" \
  -H "Content-Type: application/json" \
  -d '{"username":"<ADMIN_USER>","password":"<ADMIN_PWD>","decrypt":true,"validity":-1}' \
  | python -c 'import sys,json;print(json.load(sys.stdin)["data"]["access_token"])')

curl -o report.xlsx \
  "<FR_SERVER>/webroot/decision/view/report?viewlet=Sales/Dashboard.cpt&format=excel&access_token=$TOKEN"
```

## 4. 预览 / 导出 / 数据接口

| 用途 | 请求 |
|---|---|
| 网页预览 | `GET /webroot/decision/view/report?viewlet=<PATH>&access_token=<TOKEN>` |
| 导出 Excel/PDF/Word/图片 | 同上加 `format=excel` / `pdf` / `word` / `image` |
| 带参数导出 | 同上加 `&region=<值>&date=<值>`，参数名与模板参数一致 |
| 取报表 JSON 数据 | 同上加 `format=json`，供外部系统消费 |
| Excel 流 | `format=excel_stream` |

- `Authorization: Bearer <TOKEN>` 请求头在部分接口可用，以实机为准。
- 大报表 `format=json` 可能分批/分页，需确认返回总量。
- 路径版本差异导致 404 时，用 F12 抓界面上成功导出的请求 URL 作基准。

## 5. 调度

- 11.x 调度 REST 子路径（`/webroot/decision/schedule/...`）版本差异大，不硬编码。
- 推荐：决策平台「管理系统 → 定时调度」界面配置任务 + 结果文件输出到共享目录，外部系统读文件，比直接调调度 API 稳定。
- 需手动触发时，先确认服务账号有该任务与模板的权限，再调用，捕获 401/403 与超时。

## 6. 跨域与反向代理

前端 JS 直调第三方域名会被 CORS 拦截。用 nginx 把帆软接口代理成同域：

```nginx
location /fr/ {
  proxy_pass <FR_SERVER>/webroot/decision/;   # 部署时替换为真实上游
  proxy_set_header Host $host;
}
```

外部系统随后用同域 `/fr/token/login`、`/fr/view/report` 调用；或在决策平台配跨域白名单。不要在前端写第三方域名 URL。

## 7. 异常矩阵

| 现象 | 可能原因 | 验证 | 修复 |
|---|---|---|---|
| 401 | token 过期 / 无效 | 重新登录后单请求测试 | 重取 token；实现过期重取 |
| 403 | 账号无查看/导出权限 | 用浏览器登录同一账号点导出 | 决策平台配权限模板；用独立服务账号 |
| 404 | REST 路径版本差异 / viewlet 路径不对 / 模板未部署 | F12 抓成功请求 URL | 以抓取结果为准；确认模板在 `reportlets` 下 |
| `Access-Control-Allow-Origin` | 前端跨域直调 | F12 Network | nginx 反代 / 跨域白名单 |
| 导出中文乱码 | 服务器字体缺失 / 编码不一致 | 对比网页预览与导出文件 | 装中文字体；统一 UTF-8 |
| 导出文件为空 | 参数为空导致空集 | 带默认参数重试 | 给参数默认值；SQL 空值兜底 |
| 大报表超时 | 返回行数过大 | 看数据集行数 | 加过滤、分页、聚合、行式引擎 |
| 11.5 登录失败 | 部署开启验证码/二次校验 | F12 看登录请求字段 | 按实际请求补字段，不沿用 11.0 写法 |

## 8. 安全清单

- 产物只用 `<FR_SERVER>`、`<ADMIN_USER>`、`<ADMIN_PWD>` 占位，凭据从环境变量/密钥管理读取。
- 不把 token 写进日志、URL 分享链接或版本库；URL 中带 token 时注意代理与浏览器历史泄露风险。
- 服务账号遵循最小权限，定期轮换。
- 生产启用证书校验；`verify=False` 仅限受控内网临时排错。
- 导出/打印受权限模板控制，对接前先确认账号有对应权限。
