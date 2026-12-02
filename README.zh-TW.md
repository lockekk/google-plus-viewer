[简体中文](README.md) · **繁體中文** · [English](README.en.md)

<img src="assets/icon/app_icon_source.png" width="96" alt="Google+ 封存檔檢視器圖示">

# Google+ 封存檔檢視器

用於瀏覽、搜尋和匯出 Google Takeout 中 Google+ 資料的桌面應用程式，支援 macOS、Linux 和 Windows。所有處理都在本機完成。

## 截圖

<table>
<tr>
<td width="50%"><img src="docs/screenshots/zh-dual.jpg" alt="雙頁閱讀"><br><sub>雙頁閱讀</sub></td>
<td width="50%"><img src="docs/screenshots/zh-dark.jpg" alt="深色主題"><br><sub>深色主題</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/zh-single.jpg" alt="單頁與文件清單"><br><sub>單頁與文件清單</sub></td>
<td width="50%"><img src="docs/screenshots/zh-prefs.jpg" alt="偏好設定"><br><sub>偏好設定</sub></td>
</tr>
<tr>
<td width="50%"><img src="docs/screenshots/zh-home.png" alt="資料庫"><br><sub>資料庫</sub></td>
<td width="50%"><img src="docs/screenshots/zh-stats2.png" alt="發文時段與貼文類型"><br><sub>發文時段與貼文類型</sub></td>
</tr>
</table>

<img src="docs/screenshots/zh-stats1.png" alt="統計總覽">
<p><sub>統計總覽</sub></p>

<sub>截圖使用簡體中文介面，繁體中文介面版面相同。</sub>

## 功能

- **閱讀**：依頁面排版，單頁或雙頁顯示；相片、GIF、影片和音訊在頁面中直接呈現；長貼文自動摺疊。
- **搜尋**：依內容或人物搜尋，可限定時間範圍並排序；保留搜尋紀錄，支援上一步和下一步。
- **統計**：活躍度時間軸與高峰日、日曆熱度圖、發文時段、互動最多的人、常用詞語與主題標籤、地點和活動。
- **匯出**：列印或產生 PDF，可依年份、月份、分類、貼文類型或分享對象分割，附封面和目錄。
- **整理**：隱藏貼文，刪除個別相片或影片；原始 zip 檔案不會被修改。
- **偏好設定**：淺色、深色或自動主題；简体中文、繁體中文和 English。

## 支援的資料

貼文（文字、相片、相簿、影片、連結、轉貼、投票、打卡）、留言、+1、轉貼、分享對象、活動、活動紀錄、社群、收藏集、社交圈和網站上的 +1。支援任何語言的 Takeout 匯出，相容 HTML 和 JSON 格式，可合併分割成多個 zip 的匯出，並能找回連結失效的相片。

## 安裝

需要 2019 年 4 月之前透過 Google Takeout 匯出的 Google+ 資料（`takeout-….zip`）。

- **macOS**：開啟 `.dmg`，將應用程式拖入「應用程式」。應用程式未經 Apple 公證，macOS 會阻止它第一次開啟。用「終端機」解除這項限制（只需一次）：
  1. 開啟「終端機」：按 ⌘ + 空白鍵，輸入「終端機」，按 Return。
  2. 拷貝下面這一整行，貼到終端機視窗中，按 Return：
     ```
     xattr -dr com.apple.quarantine "/Applications/Google+ Archive Viewer.app"
     ```
  3. 沒有任何輸出就表示成功，之後照常開啟應用程式。如果出現 `No such file`，表示應用程式還不在「應用程式」中，請先把它拖進去再執行。

  不想用終端機：先試著開啟應用程式一次，然後到「系統設定」→「隱私權與安全性」，在頁面下方按一下「強制打開」。
- **Linux**：安裝 `.deb`，或執行 `.AppImage`（需要 `libmpv2`）。
- **Windows**：執行安裝程式，或使用免安裝版。

在應用程式中選擇「匯入 zip 檔案」，確認後資料會複製到本機資料庫，之後不需要原始檔案即可開啟。建置方法見 [BUILDING.md](BUILDING.md)。

## 隱私

應用程式不會上傳或下載任何資料。

## 授權

程式碼採用 MIT 授權（見 `LICENSE`）。隨附的 Noto 字型採用 SIL Open Font License（`assets/fonts/OFL.txt`、`assets/fonts/LICENSE-emoji.txt`）。
