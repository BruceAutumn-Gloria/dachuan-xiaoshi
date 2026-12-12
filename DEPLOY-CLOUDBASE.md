# 大川小食 · CloudBase 部署

这是完整校园应用的构建源码。前端、DeepSeek、账户、收藏、社区和管理接口共用一个 HTTPS 源站。发布压缩包由腾讯 CloudBase V2 HTTP 云函数运行，持久化数据使用 PostgreSQL。

## 重建和测试

在 Linux 上安装 Node.js 24、npm 和 Python 3。解压源码后进入项目目录运行以下命令。

```bash
npm ci --omit=dev --ignore-scripts
npm run package:cloudbase -- ./release/dachuan-cloudbase-full.zip
npm test
```

构建使用锁文件中的生产依赖，校验首页和每项静态资源，产出含可执行 `scf_bootstrap` 的代码包。要启用 PostgreSQL 集成测试，可将 `DACHUAN_TEST_DATABASE_URL` 设为一次性测试库的连接串；测试将修改该库、创建测试角色及临时数据库。请使用独立的测试实例。

## 数据库和云函数

1. **仅新建环境**在目标环境的 PostgreSQL 管理控制台执行 `runtime/cloudbase-install.sql`。它在一个事务中建立应用私有 schema、迁移记录和服务端受限 RPC。已有数据的环境请使用下方的 004 升级步骤，避免重建操作清单而影响旧函数。
2. 创建 **V2 HTTP 云函数**，运行时选 Node.js 24.11，上传构建得到的 ZIP。启动文件位于压缩包根目录，名称是 `scf_bootstrap`，程序监听 `0.0.0.0:9000`。
3. 在函数配置里启用 **API Key 设置**，让平台注入当前环境的 `TCB_ENV` 和 `CLOUDBASE_APIKEY`。其余私密配置见下表。在 HTTP 网关将网站根路径及子路径交给同一函数处理。

| 环境变量 | 配置 |
| --- | --- |
| `PUBLIC_ORIGIN` | 实际对外的 HTTPS 源，例如 `https://campus.example.com`。使用已配置且经验证的域名。 |
| `LOCAL_AUTH_PEPPER` | 首次部署时生成的 32 字节随机数，以 64 位十六进制文本保存于私密配置，同一数据库的所有版本与实例复用同一值。 |
| `DEEPSEEK_API_KEY` | 项目所有者通过私密配置注入的 DeepSeek 服务端凭据。 |
| `DC_ADMIN_ACCOUNT_ID` | 现任负责人的不可变账号标识。负责人可以查看问答原文、导出、管理成员与处理反馈。 |
| `GITHUB_CLIENT_ID`、`GITHUB_CLIENT_SECRET` | 来自本项目的 GitHub OAuth App，将回调地址登记为 `PUBLIC_ORIGIN/auth/github/callback`。 |
| `TENCENT_EIAM_ISSUER`、`TENCENT_EIAM_CLIENT_ID`、`TENCENT_EIAM_CLIENT_SECRET` | 腾讯云数字身份管控平台（员工版）团队目录的 issuer 和 OIDC 应用凭据。在该应用选择授权码流程、RS256、client_secret_basic，分配团队用户，并登记 `PUBLIC_ORIGIN/auth/tencent/callback`。 |
| `DATABASE_URL` | 可选。运维选择可达的原生 PostgreSQL 连接时填写。走 CloudBase HTTPS RPC 时留空。 |

首次部署后访问 `/api/health` 检查 `databaseReady` 和 `providerConfigured`，再通过首页实际提交一次搜索，打开一条菜单来源，测试注册、登录与收藏。数据库连接或私密配置缺失时，首页与菜单记录可读，依赖数据库的接口返回 HTTP 503。更换实例时保留数据库及认证盐。

## 升级和维护

开发者注册入口为 `/auth?next=%2Fadmin&mode=signup`，登录和账号状态入口为 `/admin`。首次注册不创建登录会话。同事使用注册时选择的方式再次登录后可查看申请编号。负责人在 `/admin/team` 核对编号、批准或撤销账号。成员可查看运营汇总。已配置的负责人直接使用原账号登录。同一人在不同身份提供方下有独立的申请记录。

腾讯云 CloudBase 应用账号入口使用当前环境的用户目录。CloudBase 需要启用「用户名密码」登录。同事若已在该目录开设账号，可用该身份注册团队并登录。新同事也可直接注册站内账号。腾讯云控制台主账号的凭据只在腾讯云官方控制台使用。企业已有 EIAM 目录时，可通过上表配置启用独立的企业 SSO。

### 已有 CloudBase RPC 环境升级到 004

1. 记录当前函数版本，保留原 ZIP、私密配置、公开域名和可恢复的数据库备份。核对目标环境，查询 `SELECT name FROM dachuan_private.dc_pg_migrations ORDER BY name` 确认当前版本。
2. 已有 001、002 或 003 的环境先执行 **`runtime/cloudbase-upgrade-community.sql`**。它在一个事务中检查既有迁移的校验值，补齐到 004，添加当前操作并保留旧函数的操作。可以重复执行。若校验失败，先核对版本与环境，不要修改旧迁移或删除迁移记录。
3. 查看迁移记录，确认已包含 `004_community.sql`。部署同一版本的 ZIP，保持原有的数据库、认证盐、回调地址和管理员账号标识。检查 `/api/health` 的 `databaseReady` 为 `true`。新版 RPC 连接会检查 004 是否可用。
4. 用两个测试账号验证校区和菜品筛选、申请与拒绝、申请通过后收发、已读、拉黑及解除。再从负责人账号核对 `/admin` 中的近 7 天统计。聊天审核队列只列出已举报的单条消息。普通团队账号无权查看该队列。测试完成后清理测试内容。

### 回滚函数

如果升级 SQL 失败，事务会回滚，保留原函数并排查原因。如果升级成功但新函数异常，**保留 004 数据库和操作清单，切回升级前的函数版本**。003 的旧接口没有新的私聊授权、隐私及拉黑校验。切回前在网关暂时禁止旧版向 `/api/social/chats` 及其子路径写入，待修复后的 004 版本重新完成双账号验证再恢复。不要执行旧的全量安装脚本或删除新表，这会影响新功能数据或后续恢复。核对健康接口、登录、原帖子、收藏和聊天历史。回滚不删除升级后产生的申请、已读记录和隐私设置。

### 重建操作清单

修改数据库查询后，先将 `DACHUAN_TEST_DATABASE_URL` 指向独立的 PostgreSQL 17 测试实例。运行以下命令重建清单和 SQL，再打包并测试。

```bash
node --expose-internals runtime/tools/generate-cloudbase-rpc.mjs
```

[腾讯云 V2 HTTP 云函数](https://docs.cloudbase.net/cloud-function/v2/http-function) · [V2 数据库与环境变量](https://docs.cloudbase.net/cloud-function/v2) · [PostgreSQL RPC](https://docs.cloudbase.net/database/postgresql/http/rpc)
