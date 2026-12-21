# JavaForum

[![Build and release IPA](https://github.com/olddriver07/JavaForum/actions/workflows/ipa.yml/badge.svg)](https://github.com/olddriver07/JavaForum/actions/workflows/ipa.yml)
[![License MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

JavaForum 是为 iPhone 设计的非官方 JavBus 论坛阅读器，使用 Swift、SwiftUI 和 WebKit 构建，支持 iOS 18.0 及以上版本。网页解析和阅读状态管理都在设备上完成，无需自建服务器，也没有第三方运行时依赖。

> **功能范围**　仅支持「老司机福利讨论区」（fid=2）和「求福利带带我」（fid=36）两个板块。**仅支持浏览，无法发表评论、回复帖子或发帖。** 已有的点评和回复可以正常阅读。

点首页帖子的任意位置进入详情。即使已经翻了好几页，点返回键或从屏幕左边缘右滑，仍能从刚才的位置接着读。

<p align="center">
  <img src="docs/board.png" width="265" alt="板块列表中的筛选菜单、置顶主题和配图">
  <img src="docs/topic.png" width="265" alt="帖子详情中的点评、原位复制按钮和图片">
</p>
<p align="center">模拟器离线示例 · 使用虚构的旅行主题和本地生成的图片</p>

> 目标论坛含成人内容。仅供符合当地年龄要求且有权访问的用户使用。登录、验证码和访问权限由原站管理。项目与论坛运营方无隶属关系。

## 阅读体验

- **板块**　保留原站顺序、置顶和筛选菜单，支持下拉刷新和自动翻页。
- **帖子**　首页头像、用户名和配图都能点进帖子。详情页可只看楼主、展开点评、查看作者主题、全屏缩放图片或暂停 GIF。
- **查找与收藏**　使用原站搜索和收藏夹。收藏与取消收藏会同步到论坛账号。
- **链接**　磁力、迅雷、电驴和网盘链接留在原来的段落中。点「复制」可带上识别到的提取码。
- **网络与存储**　可比较备用域名的响应时间，选择仅在 Wi-Fi 加载图片或按需加载。预读至多提前一页。支持深浅色、清理缓存和导入导出本地偏好。

更多操作、缓存范围、线路策略和网页解析位置见[使用与维护指南](docs/guide.md)。

## 获取 IPA

[下载最新 IPA](https://github.com/olddriver07/JavaForum/releases/latest/download/JavaForum-unsigned.ipa) · [所有版本与 SHA-256 校验文件](https://github.com/olddriver07/JavaForum/releases)

**IPA 未签名，不能直接安装到 iPhone。** 请使用自己的有效签名和描述文件，或按下文通过 Xcode 安装。打包无需提供 Apple 账号或证书。

推送到 `main` 后，[GitHub Actions](https://github.com/olddriver07/JavaForum/actions/workflows/ipa.yml) 会自动打包，校验通过后发布编号为 `build-<运行编号>` 的 GitHub Release。手动运行或推送 `v*` 标签时只生成构建产物，可在对应运行的 **Artifacts** 中下载 `JavaForum-unsigned`，保留 14 天。

如需校验，在同一目录下载 IPA 和同名的 `.sha256` 文件，然后执行以下命令。

```bash
shasum -a 256 -c JavaForum-unsigned.ipa.sha256
```

## 从源码运行

本项目使用 Xcode 26.3 验证。克隆后直接打开工程，无需安装额外依赖。

```bash
git clone https://github.com/olddriver07/JavaForum.git
cd JavaForum
open JavaForum.xcodeproj
```

- **模拟器体验**　选择 `JavaForum` Scheme 和 iOS 18 或更新的模拟器。在 **Edit Scheme → Run → Arguments** 中添加 `-offline-reader`，即可用本地示例浏览，无需论坛账号。取消勾选后恢复正常联网。
- **真机运行**　在项目根目录创建 `Local.xcconfig`，写入自己的开发团队和唯一 Bundle ID。该文件已被 Git 忽略。用 Xcode 选择已配对的 iPhone，按 ⌘R 运行。
- **运行测试**　选择模拟器，按 ⌘U。单元测试使用本地构造的 HTML 和模拟响应，界面测试自动进入离线模式。
- **本地打包**　在 macOS 上运行 `./scripts/build-ipa.sh`。该脚本与 Actions 共用，输出到 `build/JavaForum-unsigned.ipa`，使用公共示例标识。

`Local.xcconfig` 示例，请替换其中的两个值。

```xcconfig
DEVELOPMENT_TEAM = YOUR_TEAM_ID
JAVA_FORUM_BUNDLE_ID = com.example.yourname.JavaForum
```

## 数据与隐私

登录在原站的 WKWebView 页面内完成，客户端不收集明文密码。WebKit 在本机保留会话，各域名需要独立登录。线路测速会向已启用的域名发送匿名请求。帖子图片可能来自外部图床，访问链接时由系统交给浏览器或关联应用。

本地备份仅包含阅读和线路等偏好。登录状态、网站收藏、帖子内容、图片缓存和验证凭据均不随备份迁移。反馈问题时请移除账号、Cookie、搜索词和私人链接。

## 代码导航

| 目录 | 内容 |
| --- | --- |
| [JavaForum/Forum](JavaForum/Forum) | 登录、网页解析、线路、分页、缓存和图片加载 |
| [JavaForum/Views](JavaForum/Views) | 板块菜单、帖子、点评、媒体查看和设置 |
| [JavaForumTests](JavaForumTests) | 页面样本、链接解析、网络与存储测试 |
| [JavaForumUITests](JavaForumUITests) | 点击、滑动、阅读位置和导航测试 |

原站改版可能影响解析。维护时可先查看 [ParseForum.js](JavaForum/Forum/ParseForum.js)，再用脱敏的最小页面样本补充测试。

## 许可

项目代码采用 [MIT 许可证](LICENSE)。论坛内容、用户发布的图片及第三方商标不在本项目授权范围内。
