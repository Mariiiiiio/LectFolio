<p align="center">
  <img src="Resources/LectFolio.png" alt="LectFolio logo: a sound wave on a folded page" width="112">
</p>

<h1 align="center">LectFolio</h1>

<p align="center"><strong>Follow an English lecture live. Leave with notes in your language.</strong></p>
<p align="center">Coming to the Mac App Store · macOS 26 · Apple silicon</p>
<p align="center"><a href="https://mariiiiiio.github.io/lectfolio-site/">Website</a> · <a href="https://mariiiiiio.github.io/lectfolio-site/privacy.html">Privacy policy</a> · <strong>English</strong> · <a href="README.zh-TW.md">繁體中文</a></p>

![The English transcript with its Traditional Chinese translation on the left, study notes with source times on the right](docs/images/main.png)

LectFolio is a Mac app for Traditional Chinese speaking students in English-taught classes. You read the lecture as it happens, with the translation beside it. After class you keep study notes that point back to the moment each idea was said.

- **Keep up in class.** English and Traditional Chinese side by side, live.
- **Leave with notes you can trust.** Every point links back to its source in the transcript.
- **Nothing leaves your Mac without you choosing it.** No recordings, no LectFolio server.

## How a class goes

| | |
| --- | --- |
| **Before** | Import the handout PDF. A glossary keeps course terms translated the same way every time. |
| **During** | Read along. Notes refresh about every two minutes. Ask about the last few minutes without leaving the lecture. |
| **After** | Get a study guide with an overview, topics and key terms. Click a source time to jump back. Your own edits are never overwritten; AI changes arrive as suggestions. |
| **Study** | Export a PDF with formulas typeset properly, and the full bilingual transcript if you want it. |

## Your class stays on your Mac

- **No recordings.** Apple's on-device speech recognition turns speech into text. Audio is never saved or uploaded.
- **Notes stay local.** Transcripts, translations, notes and usage history are stored only on your Mac.
- **Keys in the Keychain.** Your API key lives in the macOS Keychain, the encrypted store that also holds your Safari and Wi-Fi passwords. Other apps need your permission to read it, and it is only sent to its own provider.

AI features send transcript text straight from your Mac to the provider you choose. The developer never sees your lectures, notes or keys. Read the [privacy policy](https://mariiiiiio.github.io/lectfolio-site/privacy.html).

<p align="center"><img src="site/images/architecture-en.svg" alt="System architecture: speech recognition, translation and storage run inside the Mac; only text goes over HTTPS to OpenAI (once approved), Anthropic or Google"></p>

## What you need

| | Used for | Cost |
| --- | --- | --- |
| Apple silicon Mac, macOS 26 or later | Everything | |
| Apple's English speech model and Traditional Chinese translation | Live transcript and translation | Free, downloaded once |
| Your own [Claude](https://console.anthropic.com/settings/keys) or [Gemini](https://aistudio.google.com/apikey) API key | Study notes, study guide, questions | Billed by the provider to you |

The live transcript and on-device translation work without any account. For Gemini, use a key from a project with billing enabled: on Google's free tier, Google may use what you send to improve its products.

## Set up before your first class

The first launch explains what leaves your Mac, then downloads what your first class needs.

<p align="center">
  <img src="docs/images/welcome.png" alt="First page: what leaves your Mac, the AI accuracy notice and the age confirmation" width="49%">
  <img src="docs/images/setup.png" alt="Second page: download the speech model and translation, allow the microphone" width="49%">
</p>

Then paste your API key in **模型與帳號** (Models & Accounts) and select **驗證並儲存** (Verify and Save). LectFolio checks the key with the provider before saving it, and you pick a model for each task.

<p align="center"><img src="docs/images/settings.png" alt="Models and accounts: a provider and model for each task" width="72%"></p>

To start, choose a microphone under **音訊輸入** (Audio Input) and select **開始聆聽** (Start Listening). An iPhone works as the microphone through Continuity Camera ([Apple's requirements](https://support.apple.com/en-gb/102546)).

## Good to know

- **AI can be wrong.** Check important points against the transcript and your course materials.
- **Recording rules.** Follow your school's rules and ask for permission where it is required.
- **18 or older.** Anthropic and Google require it for their AI services.
- **Regions.** Anthropic and Google do not serve some regions, including mainland China and Hong Kong.
- **ChatGPT.** Sign-in with a ChatGPT plan is not available yet. We will add it if OpenAI approves the app.
- **Scope.** One Mac, English speech, Traditional Chinese output. Sessions do not sync between devices and speakers are not identified.
- **More languages.** Transcribing lectures in other languages, and notes in other languages, are in development.

---

LectFolio is made by an independent developer and is not affiliated with Apple, Anthropic, Google or OpenAI. Building from source and running tests: [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
