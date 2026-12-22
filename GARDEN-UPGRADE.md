# 大川小食 — 食光小园与无边框地图增量开发包

来源：12 月 15 日既有可编辑源代码备份。保留原有 1050 条菜品/点位记录与现有功能。此包是独立重实现，不是 118.24.46.170 的私有后端源码副本。已经有正式站最新源码时，使用 garden-map.patch 做三方合并，勿覆盖更新的功能或生产数据。

## 内容
- 新导航“小园”：可交互散步、种植菜品、手账管理、音效开关、匿名公开花园。访客存储本机；登录用户使用原有会话和云端按账号隔离记录。
- /api/garden (读写)、/api/garden/public (公开且仅有菜品 ID、日期)；显式公开开关，手账私密；所有修改绑定账号指纹与同源请求。
- 005 增量迁移；原有 004 数据保留。CloudBase RPC allowlist 加入固定参数 SQL。
- 无边框高德地图。零配置保留原高德 iframe 及图标/距离/路线功能；配置官方 JS API 后可用草色青或定制风格、原生标记与缩放控件。缺少经核实坐标的标记继续使用高德搜索/地点页。距离仅复用有依据的校门距离。
- 访客花园不自动导入账号，防止不同账号混用。公开记录不带人名、手账或用户 ID。画面为独立二维轻量花园，非原内测站的精确美术资产。

## 构建 / 验收
Node 24，npm ci --ignore-scripts，node build.mjs；node --test garden-api.test.mjs。
完整测试：npm test。必须用独立 PostgreSQL 17 测试库执行迁移和 RPC 集成测试，不能在生产库跑测试。重新生成正式 RPC 允许清单：DACHUAN_TEST_DATABASE_URL=<独立测试库> node --expose-internals runtime/tools/generate-cloudbase-rpc.mjs。生成器当前会输出 cloudbase-upgrade-community.sql（包含全部增量），需核对内容后发布，或单独使用已附带的 cloudbase-upgrade-garden.sql（必须先验证）。
 
## 地图部署
在云函数环境变量设置 AMAP_JS_KEY（高德 Web 端 JS API 浏览器公钥；域名白名单限制正式域名），AMAP_STYLE_ID（默认为 fresh，或高德自定义样式 ID），AMAP_SERVICE_PATH（已经由运维配置的同源安全代理路径，如 /_AMapService）。安全密钥与 Web 服务密钥只存服务端，不进入代码。安全代理需单独配置，当前包不含代理凭据或实际访问许可。高德地图标识不得删除。
 
## 发布步骤
1. 从 GitHub 提取当前 main，与补丁逐项核对；解决冲突后进行回归测试。
2. 备份原 CloudBase 函数版本及 PostgreSQL，不更改账号、认证盐、域名、环境变量或 OAuth 回调。
3. 在独立 PG17 验证 005 与 RPC；核对正式迁移版本后执行增量 SQL。禁止重跑旧版全量安装。
4. npm run package:cloudbase -- ./release/dachuan-cloudbase-full.zip；部署原 HTTP 云函数。保留旧函数版本，失败时回滚函数代码，保留新增数据表。
5. 确认原正式链接、原 GitHub 仓库及云控制台环境不变；验收手机与电脑登录同步、两账号隔离、地图 JS Key 域名限制与代理、三校区导航及原菜品推荐。
