# 開發說明

給維護這個專案的人看的。產品介紹在 `README.md`。

## 建置

需要 Apple 晶片、macOS 26 或更新版本的 Mac，以及含 macOS 26 SDK 的 Swift 工具鏈。

```sh
bash scripts/build.sh
open 'dist/LectFolio.app'
```

- 有 Apple Development 憑證時，`build.sh` 會用它簽章，重新建置後不必重新授權鑰匙圈和麥克風。沒有憑證時改用 ad-hoc 簽章。要指定其他憑證，設定 `LECTFOLIO_SIGN_IDENTITY`。
- App 一律開啟沙盒，資料存在 `~/Library/Containers/local.Lectfolio/`。

## 預覽與截圖

預覽用範例資料和範例供應商，不收音、不送出請求，也不讀寫真正的設定：

```sh
open -n 'dist/LectFolio.app' --args --preview
```

加上 `--show <畫面>` 可以直接開啟某個畫面，可用的畫面有 `welcome`、`setup`、`settings`、`usage`、`handouts`、`history`。用 `open -n --args` 傳參數有時傳不進去，所以直接執行 App 裡的程式：

```sh
dist/LectFolio.app/Contents/MacOS/ListeningDesk --preview --show welcome
```

`bash scripts/screenshots.sh` 會從預覽重新擷取 `docs/images/` 裡的截圖，README 和網站都用這些圖。

## 產品網站

網站原始檔在 `site/`。推送到 `main` 時，GitHub Actions（`.github/workflows/pages.yml`）會用 `scripts/build-site.sh` 組裝網站並以 GitHub Pages 發布，網址是 https://mariiiiiio.github.io/LectFolio/ 。repo 是私有時不會發布，因為免費方案的 GitHub Pages 需要公開 repo。

本機預覽：

```sh
bash scripts/build-site.sh /tmp/site && open /tmp/site/index.html
```

隱私政策的正式版本是 `site/privacy.html`。

## 測試

```sh
swift test
```

會呼叫真實供應商的測試預設跳過，要明確指定才會執行。`LISTENING_DESK_VERIFY_MODEL` 可以省略：

```sh
LISTENING_DESK_VERIFY_PROVIDERS=claude,gemini ANTHROPIC_API_KEY=… GEMINI_API_KEY=… \
  LISTENING_DESK_VERIFY_MODEL=<模型 ID> swift test --filter ClassroomFlow
```

## 參考資料

- 整合文件：[Claude API](https://platform.claude.com/docs)、[Gemini API](https://ai.google.dev/gemini-api/docs)、[Sign in with ChatGPT](https://developers.openai.com/siwc)
- 公式排版：內附的 [SwiftMath](../Vendor/SwiftMath/UPSTREAM.md)，授權和字型聲明在 [Vendor/SwiftMath](../Vendor/SwiftMath)
