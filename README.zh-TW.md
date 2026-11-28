<p align="center">
  <img src="Resources/LectFolio.png" alt="LectFolio 標誌：折角紙張上的聲波" width="112">
</p>

<h1 align="center">LectFolio 跟頻</h1>

<p align="center"><strong>上課跟得上英文，課後帶走繁中筆記。</strong></p>
<p align="center">即將登上 Mac App Store · macOS 26 · Apple 晶片</p>
<p align="center"><a href="https://mariiiiiio.github.io/lectfolio-site/zh.html">網站</a> · <a href="https://mariiiiiio.github.io/lectfolio-site/privacy-zh.html">隱私政策</a> · <a href="README.md">English</a> · <strong>繁體中文</strong></p>

![左側是英文逐字稿與繁中翻譯，右側是附來源時間的課堂筆記](docs/images/main.png)

LectFolio 是一款 Mac App，專為在英語授課課堂上課、以繁體中文為母語的學生設計。老師講課時，你會看到英文逐字稿，旁邊同步顯示繁中翻譯。下課後，你會有一份課堂筆記，每個重點都能點回老師說那句話的時間。

- **上課跟得上**：英文和繁中並排，即時出現。
- **筆記可以對照**：每個重點都連回逐字稿裡的出處。
- **你決定什麼離開 Mac**：不錄音，也沒有 LectFolio 的伺服器。

## 一堂課怎麼用

| | |
| --- | --- |
| **課前** | 匯入講義 PDF。詞彙表讓課程用語每次都翻得一致。 |
| **課中** | 邊聽邊看。筆記約每 2 分鐘更新一次。聽不懂剛剛那段時可以直接提問，不必離開課堂畫面。 |
| **課後** | 產生學習筆記，包含整體摘要、主題和關鍵詞。點來源時間就能跳回逐字稿。你修改過的段落不會被覆蓋，AI 的更動會以建議的方式出現。 |
| **複習** | 匯出 PDF，公式正確排版；需要的話也可以附上完整的雙語逐字稿。 |

## 你的課堂內容留在你的 Mac

- **不錄音**：用 Apple 的裝置端語音辨識轉成文字，不保存也不上傳錄音。
- **筆記只存在本機**：逐字稿、翻譯、筆記和用量紀錄都只存在這台 Mac。
- **key 存在鑰匙圈**：API key 存在 macOS 的「鑰匙圈」，也就是系統內建、加密保存密碼的地方，Safari 和 Wi-Fi 的密碼也存在這裡。其他 App 要經過你同意才能讀取，key 也只會送到所屬的供應商。

AI 功能會把逐字稿文字從你的 Mac 直接送到你選的供應商。開發者看不到你的課堂內容、筆記或 key。詳見[隱私政策](https://mariiiiiio.github.io/lectfolio-site/privacy-zh.html)。

<p align="center"><img src="site/images/architecture-zh.svg" alt="系統架構：語音辨識、翻譯與儲存都在 Mac 裡完成；只有文字透過 HTTPS 送到 OpenAI（核准後）、Anthropic 或 Google"></p>

## 需要準備什麼

| 項目 | 用途 | 費用 |
| --- | --- | --- |
| Apple 晶片、macOS 26 或更新版本的 Mac | 全部功能 | |
| Apple 的英文語音模型與繁中翻譯 | 即時逐字稿與翻譯 | 免費，只需下載一次 |
| 你自己的 [Claude](https://console.anthropic.com/settings/keys) 或 [Gemini](https://aistudio.google.com/apikey) API key | 課堂筆記、學習筆記、課堂提問 | 由供應商向你收費 |

沒有任何帳號也能使用即時英文逐字稿和本機翻譯。Gemini 請使用已啟用付費的專案 key：在 Google 的免費方案下，Google 可能會把送出的內容用於改進產品。

## 第一堂課前先準備好

第一次開啟時，App 會先說明哪些內容會離開你的 Mac，再下載第一堂課需要的資源。

<p align="center">
  <img src="docs/images/welcome.png" alt="第一頁：哪些內容會離開 Mac、AI 可能有誤、年齡確認" width="49%">
  <img src="docs/images/setup.png" alt="第二頁：下載語音模型與翻譯、允許麥克風" width="49%">
</p>

接著在 **模型與帳號** 貼上 API key，按 **驗證並儲存**。LectFolio 會先向供應商確認這組 key 可以使用才儲存，你再為每項工作選擇模型。

<p align="center"><img src="docs/images/settings.png" alt="模型與帳號：每項工作各自選擇供應商與模型" width="72%"></p>

開始上課時，在 **音訊輸入** 選擇麥克風，再按 **開始聆聽**。iPhone 可以透過「接續互通相機」當作麥克風（[Apple 的使用條件](https://support.apple.com/zh-tw/102546)）。

## 使用須知

- **AI 可能有誤**：重要內容請對照逐字稿和課程資料。
- **錄音規定**：請遵守學校規定，並在需要時取得同意。
- **年滿 18 歲**：Anthropic 和 Google 的 AI 服務都有這項要求。
- **地區**：Anthropic 和 Google 不提供服務的地區包括中國大陸和香港。
- **ChatGPT**：目前還不能用 ChatGPT 方案登入。如果 OpenAI 核准，我們會加入這項功能。
- **範圍**：一台 Mac、英文語音、繁體中文輸出。場次不會在裝置之間同步，也不會區分說話者。
- **更多語言**：記錄其他語言的課堂、產生其他語言的筆記，這兩項功能正在開發中。

---

LectFolio 由獨立開發者製作，與 Apple、Anthropic、Google、OpenAI 沒有合作或隸屬關係。從原始碼建置與測試的說明見 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md)。
