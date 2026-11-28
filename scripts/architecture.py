#!/usr/bin/env python3
"""Draws site/images/architecture-{en,zh}.svg from one layout, so both languages stay in step."""
from pathlib import Path
from html import escape

TEAL, NAVY, RED, CLOUD, INK, MUTED = "#13707a", "#1f2a44", "#d93a35", "#c85a43", "#1f2a44", "#6b7785"
FONT = "-apple-system, 'Helvetica Neue', 'PingFang TC', 'Noto Sans TC', 'Microsoft JhengHei', sans-serif"

TEXT = {
    "en": {
        "title": "LectFolio · System Architecture",
        "subtitle": "Audio stays on the Mac · only text goes to the cloud",
        "boundary": "YOUR MAC  ·  Trust boundary: audio never leaves the Mac",
        "ui": "SwiftUI Interface (DeskView)",
        "user": ["Student"],
        "audio": "Audio", "notes": "Captions & notes",
        "asr": ("On-Device ASR", "Apple SpeechAnalyzer"),
        "discard": "Audio discarded locally",
        "model": "DeskModel  ·  State, Scheduler & Queues",
        "triggers": "Triggers", "trigger_items": ["Final caption", "120 s timer", "Summarize", "End session"],
        "kick": "kick",
        "lanes": [("Caption lane", "Review ≤8 / batch"), ("Notes lane", "Summary → Study guide"), ("Live Q&A", "No queue")],
        "infer": ("infer & ModelRouting", "Validate · Dispatch · Log"),
        "translate": ("On-Device Translation", "Apple Translation"),
        "chatgpt": ("ChatGPT Client", "Pending OpenAI approval"),
        "api": ("API Client", "Your API key · ≤3 per provider"),
        "https": "HTTPS · text only",
        "clouds": [("OpenAI", "ChatGPT plan, once approved"), ("Anthropic", "Claude API · your key"), ("Google", "Gemini API · your key")],
        "stores": [("Sessions/*.json", ""), ("Handouts/", ""), ("Requests.jsonl", "request log"), ("TokenUsage.json", ""), ("Keychain", "API keys · ChatGPT token")],
        "legend": "Legend", "legend_items": ["On-Mac process", "Cloud provider", "Local storage", "User / routing", "Not yet available"],
    },
    "zh": {
        "title": "LectFolio · 系統架構",
        "subtitle": "音訊只留在 Mac 上 · 只有文字會傳送到雲端",
        "boundary": "你的 MAC  ·  信任邊界：音訊絕不離開 Mac",
        "ui": "SwiftUI 介面（DeskView）",
        "user": ["學生"],
        "audio": "音訊", "notes": "字幕與筆記",
        "asr": ("裝置端語音辨識", "Apple SpeechAnalyzer"),
        "discard": "音訊於本機丟棄",
        "model": "DeskModel  ·  狀態、排程器與佇列",
        "triggers": "觸發條件", "trigger_items": ["最終字幕", "120 秒計時器", "產生摘要", "結束課程"],
        "kick": "啟動",
        "lanes": [("字幕通道", "校對（每批 ≤8）"), ("筆記通道", "摘要 → 學習筆記"), ("即時問答", "不排隊")],
        "infer": ("infer & ModelRouting", "驗證 · 派送 · 記錄"),
        "translate": ("裝置端翻譯", "Apple Translation"),
        "chatgpt": ("ChatGPT 用戶端", "等待 OpenAI 核准"),
        "api": ("API 用戶端", "你的 API key · 每家 ≤3 個並行"),
        "https": "HTTPS · 僅傳送文字",
        "clouds": [("OpenAI", "ChatGPT 方案（核准後）"), ("Anthropic", "Claude API · 你的 key"), ("Google", "Gemini API · 你的 key")],
        "stores": [("Sessions/*.json", ""), ("Handouts/", ""), ("Requests.jsonl", "請求紀錄"), ("TokenUsage.json", ""), ("Keychain 鑰匙圈", "API key · ChatGPT 憑證")],
        "legend": "圖例", "legend_items": ["Mac 本機處理", "雲端供應商", "本機儲存", "使用者 / 路由", "尚未開放"],
    },
}


def text(x, y, s, size=20, fill="#fff", weight=400, anchor="middle"):
    return f'<text x="{x}" y="{y}" font-size="{size}" fill="{fill}" font-weight="{weight}" text-anchor="{anchor}">{escape(s)}</text>'


def box(x, y, w, h, fill, title, sub="", dashed=False, rx=12, title_size=21):
    stroke = f' stroke="{fill}" stroke-width="3" stroke-dasharray="10 7"' if dashed else ""
    body = "#fff" if dashed else fill
    color = fill if dashed else "#fff"
    cy = y + h / 2
    parts = [f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{body}"{stroke}/>']
    if sub:
        parts += [text(x + w / 2, cy - 4, title, title_size, color, 700), text(x + w / 2, cy + 21, sub, 17, color)]
    else:
        parts.append(text(x + w / 2, cy + 7, title, title_size, color, 700))
    return "".join(parts)


def arrow(x1, y1, x2, y2, color=NAVY, dashed=False, both=False):
    d = ' stroke-dasharray="8 6"' if dashed else ""
    start = f' marker-start="url(#a{color[1:]})"' if both else ""
    return f'<line x1="{x1}" y1="{y1}" x2="{x2}" y2="{y2}" stroke="{color}" stroke-width="2.5"{d}{start} marker-end="url(#a{color[1:]})"/>'


def cloud(cx, cy, title, sub):
    bumps = [(-92, 8, 32), (-52, -16, 38), (4, -24, 42), (58, -14, 36), (96, 8, 30), (54, 22, 34), (-6, 24, 36), (-60, 22, 32)]
    circles = "".join(f'<circle cx="{cx + dx}" cy="{cy + dy}" r="{r}" fill="{CLOUD}"/>' for dx, dy, r in bumps)
    return circles + text(cx, cy - 2, title, 22, "#fff", 700) + text(cx, cy + 22, sub, 16, "#fff")


def cylinder(x, y, w, title, sub):
    h, ry = 80, 11
    shape = (f'<path d="M{x} {y + ry} v{h - ry * 2} a{w / 2} {ry} 0 0 0 {w} 0 v{-(h - ry * 2)}" fill="#edf1f4" stroke="#9aa7b3" stroke-width="2"/>'
             f'<ellipse cx="{x + w / 2}" cy="{y + ry}" rx="{w / 2}" ry="{ry}" fill="#f6f8fa" stroke="#9aa7b3" stroke-width="2"/>')
    if sub:
        return shape + text(x + w / 2, y + 47, title, 19, INK, 700) + text(x + w / 2, y + 69, sub, 15, INK)
    return shape + text(x + w / 2, y + 56, title, 19, INK, 700)


def draw(t):
    markers = "".join(
        f'<marker id="a{c[1:]}" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" markerHeight="7" orient="auto-start-reverse"><path d="M0 0L10 5L0 10z" fill="{c}"/></marker>'
        for c in (NAVY, TEAL, CLOUD))
    s = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1920 1000" font-family="{FONT}">',
         f'<defs>{markers}</defs><rect width="1920" height="1000" fill="#fff"/>',
         text(60, 92, t["title"], 46, INK, 800, "start"), text(60, 132, t["subtitle"], 25, MUTED, 400, "start"),
         f'<rect x="280" y="165" width="1280" height="800" fill="none" stroke="{RED}" stroke-width="4" stroke-dasharray="22 12"/>',
         text(305, 201, t["boundary"], 22, RED, 700, "start"),
         box(320, 220, 1208, 56, TEAL, t["ui"]),
         arrow(910, 280, 910, 318, TEAL, both=True)]
    # Student and the audio / notes paths
    s.append(f'<rect x="40" y="400" width="200" height="180" rx="18" fill="{NAVY}"/>')
    for i, line in enumerate(t["user"]):
        s.append(text(140, 498 + i * 28 - (len(t["user"]) - 1) * 14, line, 24, "#fff", 700))
    s += [f'<polyline points="318,248 140,248 140,396" fill="none" stroke="{NAVY}" stroke-width="2.5" marker-end="url(#a{NAVY[1:]})"/>',
          text(148, 237, t["notes"], 16, INK, 700, "start"),
          arrow(240, 432, 318, 402), text(276, 395, t["audio"], 16, INK, 700, "end"),
          box(320, 340, 240, 118, TEAL, *t["asr"]),
          f'<polygon points="330,476 382,476 394,494 382,512 330,512 320,494" fill="{RED}"/>', text(357, 501, "STOP", 16, "#fff", 800),
          text(406, 501, t["discard"], 19, RED, 700, "start"),
          arrow(560, 400, 636, 400, TEAL), text(600, 370, "EN p50", 14, TEAL, 700), text(600, 388, "0.79 s", 14, TEAL, 700)]
    # DeskModel
    s += [f'<rect x="638" y="320" width="542" height="448" fill="#f3f8f9" stroke="{TEAL}" stroke-width="2.5"/>',
          text(910, 358, t["model"], 21, INK, 700),
          text(664, 406, t["triggers"], 19, TEAL, 700, "start")]
    s += [text(682, 434 + i * 23, "•  " + item, 18, INK, 400, "start") for i, item in enumerate(t["trigger_items"])]
    s += [arrow(836, 489, 846, 489, NAVY),
          f'<polygon points="892,444 937,489 892,534 847,489" fill="#fff" stroke="{TEAL}" stroke-width="2.5"/>',
          text(892, 496, t["kick"], 17, INK, 700)]
    for i, (title, sub) in enumerate(t["lanes"]):
        y = 380 + i * 84
        s.append(box(952, y, 215, 66, TEAL, title, sub, rx=6, title_size=19))
        sx, sy = ((920, 461), (937, 489), (920, 517))[i]
        s.append(arrow(sx, sy, 950, y + 33, TEAL))
    s += [arrow(1060, 616, 1060, 658), box(664, 660, 495, 87, NAVY, *t["infer"], rx=8)]
    # Right column and providers
    s += [arrow(1180, 400, 1238, 400, TEAL), box(1240, 340, 288, 118, TEAL, *t["translate"]),
          arrow(1159, 690, 1238, 582), box(1240, 525, 288, 93, TEAL, *t["chatgpt"], dashed=True),
          arrow(1159, 704, 1238, 700), box(1240, 653, 288, 93, TEAL, *t["api"], title_size=21),
          text(1745, 492, t["https"], 19, CLOUD, 700)]
    for (title, sub), cy in zip(t["clouds"], (572, 745, 895)):
        s.append(cloud(1745, cy, title, sub))
    s += [arrow(1528, 572, 1616, 572, CLOUD, dashed=True), arrow(1528, 690, 1616, 742, CLOUD), arrow(1528, 712, 1616, 884, CLOUD)]
    # Local storage
    for (title, sub), x in zip(t["stores"], (320, 545, 740, 988, 1236)):
        s.append(cylinder(x, 852, 225 if x == 1236 else 200 if x in (320, 740, 988) else 172, title, sub))
    # Legend
    s += [f'<rect x="28" y="720" width="232" height="246" fill="#fff" stroke="#c9d1d9" stroke-width="2"/>',
          text(48, 756, t["legend"], 19, INK, 700, "start")]
    swatches = [f'fill="{TEAL}"', f'fill="{CLOUD}"', 'fill="#edf1f4" stroke="#9aa7b3" stroke-width="1.5"', f'fill="{NAVY}"',
                f'fill="#fff" stroke="{TEAL}" stroke-width="2" stroke-dasharray="4 3"']
    for i, (label, sw) in enumerate(zip(t["legend_items"], swatches)):
        y = 776 + i * 35
        s += [f'<rect x="48" y="{y}" width="22" height="22" rx="3" {sw}/>', text(82, y + 18, label, 18, INK, 400, "start")]
    s.append("</svg>")
    return "".join(s)


out = Path(__file__).resolve().parent.parent / "site" / "images"
out.mkdir(parents=True, exist_ok=True)
for lang, t in TEXT.items():
    (out / f"architecture-{lang}.svg").write_text(draw(t))
    print(out / f"architecture-{lang}.svg")
