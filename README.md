# 抖抖（Doudou）

一个 Material Design 3 风格的抖音第三方只读客户端，使用 Flutter 编写，支持 Android、iOS、Windows 和 Web。

> 非官方项目，与抖音、字节跳动无任何关联，仅供学习与个人使用。

## 功能

- 首页推荐 / 关注双流，长按左半屏临时加速，支持自动连播、听视频、单条循环与沉浸模式；长按右侧播放设置可切换清晰度；设置里可粘贴链接或分享文案导入作品
- 横屏看视频：手机横屏等矮宽视口自动收起底部导航，简介收窄、操作列缩放到可用高度；横屏容器里的竖屏视频在「智能适配」下完整显示；作品播放页可一键进入 / 退出横屏全屏沉浸模式
- 首页双栏瀑布流：顶栏与设置里可一键切换「全屏滑动 / 双栏瀑布流」，选择会持久化；瀑布流按封面宽高比两列均衡排布，支持下拉刷新与滚动到底自动加载更多，卡片沿用作品网格样式
- 视频播放器优化（参考 chewie / better_player 等开源播放器的常见做法）：缓冲时显示加载指示器；视频上水平拖动快进 / 快退并显示目标时间预览，松手后跳转；播放过程中出错自动切换到下一个播放地址或重新签发地址；应用切到后台保存播放进度
- 搜索视频、用户、直播、话题，带搜索联想、热榜入口与可逐条删除的搜索历史，支持排序与发布时间筛选；话题结果可直接进入话题详情与作品列表
- 评论区支持最热 / 最新排序、楼中楼回复、评论与回复点赞、图片与表情包预览、抖音官方表情
- 私信会话列表、折叠群聊、未读角标、好友备注；聊天页采用 Material 3 布局：表情面板分「互动表情 / 表情 / 收藏 / GIF」四组，支持发送动态表情、收藏表情与热门 GIF，更多菜单可切换消息免打扰与置顶聊天（本机立即生效并同步抖音服务端，同步失败时保留本机设置并提示），最新消息带已读回执；打开会话同步服务端已读；群聊顶栏可查看群聊资料（群名、人数、公告/简介与成员列表）；作者主页可直接发起私信（已有会话直接进入，没有则按官方协议新建单聊）；分享面板可把作品以卡片转发给私信好友；聊天页支持发送图片（JPG / PNG / GIF / WebP）与视频（自动抽取视频画面作为封面，失败时可手动选择封面），媒体先上传到 ImageX / VOD 再以官方媒体消息发送
- 通知中心：点赞、评论、关注、@ 我，支持按分组筛选、未读角标与分页加载、进入自动标为已读；点击直达作品，评论 / @我 类通知自动拉起评论区
- 直播播放与弹幕消息，支持清晰度切换、HLS / FLV 切换与 Web 端内置 hls.js；直播间发言与点赞直播间由房间页同源签名发出：Web 预览经本机抖音窗口，Android / iOS 经 App 内置隐藏 WebView（需先在「设置 → 账号与登录 → 抖音网页登录与验证」登录）；直播间底部可关注主播（走关注接口）与点赞直播间
- 作品保存：视频下载可选清晰度并支持断点续传，图文作品可逐张保存；Android / iOS 保存后自动写入系统相册（Android 经 MediaStore 写入「抖抖」相册目录，旧版本需存储权限；iOS 存入照片库），Windows 等桌面端落盘到「抖抖」目录；作者主页支持批量保存已加载作品（Web 端交浏览器处理）
- 视频弹幕：展示官方弹幕并可在当前播放进度发送弹幕；设置里可调弹幕字号与不透明度
- 抖音收藏夹：浏览云端收藏夹、新建 / 重命名 / 删除收藏夹（可设公开或私密）、把作品收藏到指定收藏夹以及把作品移出收藏夹；「不感兴趣」在登录时会同步上报抖音
- 点赞 / 收藏使用作品真实 `aweme_type` 与作品页 referer，提交中忽略连点，计数在写接口确认后更新
- 个人页作品、喜欢、收藏、观看历史、收藏夹、关注与粉丝
- 话题、音乐、热榜、作者主页等详情页
- 登录支持扫码、Cookie 与「抖音窗口」（Web 预览服务下由本机 Edge / Chrome 页内官方签名）；Android / iOS 端可在「设置 → 抖音网页登录与验证」内置 WebView 里登录或完成滑块验证
- 点赞、收藏、评论等写操作统一由抖音官方网页脚本签名（Web 走本机浏览器桥，Android / iOS 走 App 内置隐藏 WebView）；无页面签名环境时拒绝裸 HTTP 写请求，避免抖音判定未登录并登出账号
- Material Design 3 主题、动态取色、深色模式、字体缩放
- 多平台独立构建，产物通过 GitHub Actions Artifacts 分发

## 平台

| 平台 | 状态 | 说明 |
| --- | --- | --- |
| Android | 支持 | 构建 release APK，默认使用 debug 签名 |
| iOS | 支持 | 构建无签名 `.ipa`，需要自行签名安装 |
| Windows | 支持 | 构建 x64 release 目录并打包 zip |
| Web | 支持 | 附带同源代理，用于本地预览 |

## 环境

- Flutter `3.47.5`（stable）
- Dart `3.13.4`

主要依赖：`http`、`video_player`、`cached_network_image`、`shared_preferences`、`url_launcher`、`share_plus`、`path_provider`、`crypto`、`web`、`pointycastle`。

## 快速开始

```bash
flutter pub get
flutter run -d chrome
```

### 各平台构建

```bash
# Android
flutter build apk --release --no-tree-shake-icons

# Windows
flutter build windows --release --no-tree-shake-icons

# iOS（无签名 IPA）
flutter build ios --release --no-codesign --no-tree-shake-icons

# Web
flutter build web --release --no-wasm-dry-run --no-tree-shake-icons
```

### 本地 Web 预览

```bash
node tool/preview_server.js
```

打开 `http://127.0.0.1:8080`。预览服务会为 `/aweme`、`/ttwid`、`/webid`、`/resolve`、`/media`、`/imapi`、`/live`、`/passport` 提供同源代理，避免浏览器 CORS 限制。

### 测试

```bash
flutter analyze --no-pub
flutter test --concurrency=1
```

## 登录

在设置页粘贴抖音 Cookie（支持纯 Cookie 字符串、请求头、cURL、浏览器导出的 JSON 等多种格式）。Cookie 只保存在本机 `SharedPreferences` 中，不会上传到任何服务器。

## GitHub Actions

仓库包含四个独立工作流：

- `build-android.yml`：构建 release APK，上传 `doudou-android`
- `build-windows.yml`：构建 Windows release，上传 `doudou-windows`
- `build-ios.yml`：构建无签名 IPA，上传 `doudou-ios`
- `ci.yml`：执行 `flutter analyze` 与 `flutter test`

三个平台互不依赖，可在 Actions 页面分别手动触发。构建完成后只上传 Artifacts，不发布 GitHub Release。

## 参考的开源项目

本项目的协议、接口字段与部分交互设计参考了以下项目：

| 项目 | 许可证 | 参考内容 |
| --- | --- | --- |
| [Amor5207/douyin-tv](https://github.com/Amor5207/douyin-tv) | GPL-3.0 | `a_bogus` 签名（Abogus.java）、Dtrait、passport 登录流程、搜索参数、直播弹幕客户端 |
| [xianyulolo8/douyin-spark](https://github.com/xianyulolo8/douyin-spark) | MIT | 私信 protobuf 信封、命令号（100 / 301 / 610 / 2043）、会话字段含义 |
| [81199000/DouDuo](https://github.com/81199000/DouDuo) | 见仓库 | 私信字段实测结论、本机已读标记方案、通知接口 `is_mark_read` 参数 |
| [cv-cat/DouYin_Spider](https://github.com/cv-cat/DouYin_Spider) | 见仓库 | 私信视频 / 图文分享卡片（aweType 800 / 0）字段结构 |
| [hnlyzxf/douyin-emoji](https://hnlyzxf.github.io/douyin-emoji/) | 见仓库 | 仅用于核对抖音表情元数据（隐藏 / 限时表情与完整表情库），未引入其代码或图片资源 |
| [EmojiCenter](https://www.emojicenter.com/zh/douyin-emojis/)、[Emojiall](https://www.emojiall.com/zh-hans/platform-douyin)、[HaoEmoji](https://www.haoemoji.com/) | 第三方资料站 | 表情名称与分类对照 |

框架与设计规范：

- [Flutter](https://flutter.dev/)
- [Material Design 3](https://m3.material.io/)

抖音表情、头像、视频、音乐等内容的版权归抖音及原作者所有；本项目未直接打包或分发这些资源。

## 免责声明

- 本项目仅用于学习 Flutter、Material Design 3 与网络协议分析，请勿用于商业用途。
- 抖音接口可能随时变更或触发风控，本项目不保证长期可用。
- 请遵守抖音的用户协议与相关法律法规，因使用本项目产生的一切后果由使用者自行承担。

## 许可证

本项目基于 [GNU General Public License v2.0](LICENSE) 开源。
