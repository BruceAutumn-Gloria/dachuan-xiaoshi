# 大川小食

大川小食提供四川大学校园菜单、高德美食地图、DeepSeek 选餐和校园交流。

| 入口 | 用途 |
| --- | --- |
| [腾讯云用户站](https://sensible-skink-d3gg805bw0f8e108e-1555838367.ap-shanghai.app.tcloudbase.com/) | 浏览校园菜单与周边美食 |
| [高德美食地图](https://sensible-skink-d3gg805bw0f8e108e-1555838367.ap-shanghai.app.tcloudbase.com/#map) | 在网页内拖动和缩放地图，切换校区、选择门店 |
| [小食 AI](https://sensible-skink-d3gg805bw0f8e108e-1555838367.ap-shanghai.app.tcloudbase.com/#ai) | 通过腾讯云后端使用 DeepSeek 检索和对话 |
| [GitHub Pages 前端预览](https://bruceautumn-gloria.github.io/dachuan-xiaoshi/) | 网页预览，正式 AI 服务请使用腾讯云用户站 |
| [团队注册](https://sensible-skink-d3gg805bw0f8e108e-1555838367.ap-shanghai.app.tcloudbase.com/auth?next=%2Fadmin&mode=signup) · [后台登录](https://sensible-skink-d3gg805bw0f8e108e-1555838367.ap-shanghai.app.tcloudbase.com/admin) | 申请大川小食运营后台访问权限 |

## 2026 年 12 月 · 三校区选餐与社区版

- 三校区合计 1,050 条菜品与点位记录。望江 910、华西 86、江安 54。现场记录保留原始价签与计量单位，资料线索需复核，地图中另保留两家原有校内餐厅。完整性按已归档点位计算。
- 选餐支持 16 个品类、地点、餐期、整餐预算和最多三道对比。小食 AI 识别需求，检索菜库并按出处返回结果。云端 DeepSeek 用于解析与选择，离线模式运行本地检索。
- 广场支持按校区、话题和菜品关联的文字发帖、评论、点赞、收藏与举报。私聊支持申请、接收、拒绝、收件设置、已读、拉黑和举报。消息通过轮询刷新。
- 我的页面可管理口味、个人地图、收藏、足迹和消息。后台汇总社区统计。新版前端已停止自动提交搜索样本，云端 AI 对话保留原有历史和运营查看能力。此次没有训练模型。

## 源码与测试

开发以 [完整可编辑源码](dachuan-public-source.tar.gz) 内的 source 目录 为准。提交到 main 后，GitHub Actions 测试服务端与静态站后发布 [Pages 预览](https://bruceautumn-gloria.github.io/dachuan-xiaoshi/)。静态站只读公开资料和本机状态。账号、动态、私聊、云端对话及管理后台使用腾讯云同源站点。GitHub 发布不会自动改动生产库或云函数。

使用 Node.js 24、npm 和 Python 3。

```sh
tar -xzf dachuan-public-source.tar.gz
cd source
npm ci --ignore-scripts
npm run pages
npm test
npm start
```

本地站点为 http://127.0.0.1:3000 。连接 PostgreSQL 的集成测试只在临时测试库上运行。单文件预览可在安装 esbuild 后使用 `npm run preview:single` 生成。

## 腾讯云更新

按 [CloudBase 部署与回滚](DEPLOY-CLOUDBASE.md) 操作。已有环境先留存当前函数和数据库备份，运行 [增量迁移](dachuan-cloudbase-upgrade-community.sql)，再将 [V2 HTTP 函数包](dachuan-cloudbase-full.zip) 上传到原函数。保留原有域名、路由和私密配置。全新初始化 SQL 仅用于空库。旧版迁移、dachuan-cn-source.tar.gz 及 dachuan-cloudbase-source.tar.gz 供历史版本追溯。最新源码使用 dachuan-public-source.tar.gz。

## 共创

- **GitHub 代码协作**。可以 Fork 当前仓库、提 Issue 和 Pull Request。获得直接协作权限的同事从[仓库邀请页](https://github.com/BruceAutumn-Gloria/dachuan-xiaoshi/invitations)接受邀请。需要写权限时将 GitHub 用户名发给负责人。
- **腾讯云后端开发**。已授权的共创者进入[项目 CloudBase 环境](https://tcb.cloud.tencent.com/dev?envId=sensible-skink-d3gg805bw0f8e108e#/cloud-function/overview)。同事可[注册腾讯云](https://cloud.tencent.com/register)，再将[账号 ID（UIN）](https://console.cloud.tencent.com/developer)给负责人，由负责人从 [CAM 协作者管理](https://console.cloud.tencent.com/cam/user/userType)授权。
- **运营后台**。先注册团队账号，再登录，将申请编号发给负责人审核。
