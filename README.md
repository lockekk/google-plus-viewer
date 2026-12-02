**简体中文** · [繁體中文](README.zh-TW.md) · [English](README.en.md)

<img src="assets/icon/app_icon_source.png" width="96" alt="Google+ 存档查看器图标">

# Google+ 存档查看器

用于浏览、搜索和导出 Google Takeout 中 Google+ 数据的桌面应用，支持 macOS、Linux 和 Windows。所有处理都在本地完成。

## 截图

<table>
<tr>
<td width="50%"><img src="docs/screenshots/zh-dual.jpg" alt="双页阅读"><br><sub>双页阅读</sub></td>
<td width="50%"><img src="docs/screenshots/zh-dark.jpg" alt="深色主题"><br><sub>深色主题</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/zh-single.jpg" alt="单页与文档列表"><br><sub>单页与文档列表</sub></td>
<td width="50%"><img src="docs/screenshots/zh-prefs.jpg" alt="偏好设置"><br><sub>偏好设置</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/zh-home.png" alt="资料库"><br><sub>资料库</sub></td>
<td width="50%"><img src="docs/screenshots/zh-stats2.png" alt="发帖时段与帖子类型"><br><sub>发帖时段与帖子类型</sub></td>
</tr>
</table>

<img src="docs/screenshots/zh-stats1.png" alt="统计概览">
<p><sub>统计概览</sub></p>

## 功能

- **阅读**：按页排版，单页或双页显示；照片、GIF、视频和音频在页面中直接呈现；长帖子自动折叠。
- **搜索**：按内容或人物搜索，可限定时间范围并排序；保留搜索记录，支持前进和后退。
- **统计**：活跃度时间线与高峰日、日历热力图、发帖时段、互动最多的人、常用词语与话题标签、地点和活动。
- **导出**：打印或生成 PDF，可按年份、月份、分类、帖子类型或分享对象拆分，附封面和目录。
- **整理**：隐藏帖子，删除个别照片或视频；原始 zip 文件不会被修改。
- **偏好设置**：浅色、深色或自动主题；简体中文、繁體中文和 English。

## 支持的数据

帖子（文字、照片、相册、视频、链接、转发、投票、签到）、评论、+1、转发、分享对象、活动、动态记录、社群、收藏集、圈子和网站上的 +1。支持任意语言的 Takeout 导出，兼容 HTML 和 JSON 格式，可合并拆分成多个 zip 的导出，并能找回链接失效的照片。

## 安装

需要 2019 年 4 月之前通过 Google Takeout 导出的 Google+ 数据（`takeout-….zip`）。

- **macOS**：打开 `.dmg`，将应用拖入“应用程序”。应用未经 Apple 公证，macOS 会阻止它第一次打开。用终端解除这一限制（只需一次）：
  1. 打开“终端”：按 ⌘ + 空格，输入“终端”，按回车。
  2. 复制下面这一整行，粘贴到终端窗口里，按回车：
     ```
     xattr -dr com.apple.quarantine "/Applications/Google+ Archive Viewer.app"
     ```
  3. 没有任何输出就表示成功，之后像平常一样打开应用。如果提示 `No such file`，说明应用还不在“应用程序”中，请先把它拖进去再运行。

  不想用终端：先试着打开应用一次，然后到“系统设置”→“隐私与安全性”，在页面下方点按“仍要打开”。
- **Linux**：安装 `.deb`，或运行 `.AppImage`（需要 `libmpv2`）。
- **Windows**：运行安装程序，或使用便携版。

在应用中选择“导入 zip 文件”，确认后数据会复制到本地资料库，之后无需原始文件即可打开。构建方法见 [BUILDING.md](BUILDING.md)。

## 隐私

应用不上传、也不下载任何数据。

## 许可

代码采用 MIT 许可（见 `LICENSE`）。随附的 Noto 字体采用 SIL Open Font License（`assets/fonts/OFL.txt`、`assets/fonts/LICENSE-emoji.txt`）。
