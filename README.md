# EngFix

Sửa tiếng Anh ngay chỗ đang gõ, ở hầu hết app trên macOS. Gõ hoặc bôi đen một câu, bấm icon nhỏ hiện cạnh con trỏ, EngFix đưa ra bản sửa ngữ pháp và bản viết tự nhiên hơn, kèm giải thích bằng tiếng Việt.

*EngFix is a small native macOS app that fixes English grammar and suggests more natural phrasing wherever you type. Its interface and explanations are in Vietnamese. Bring your own API key, or use Apple's on-device model.*

<img src="docs/popup.png" width="420" alt="Popup EngFix: bản sửa ngữ pháp, bản tự nhiên hơn và phần giải thích">

## Tính năng

- **Icon tự hiện** sau khi gõ tiếng Anh rồi dừng, hoặc khi bôi đen chữ trong ô soạn thảo.
- **Hai bản gợi ý:** *Sửa ngữ pháp* giữ sát câu gốc, *Tự nhiên hơn* viết lại như người bản xứ. Chữ thay đổi được tô xanh.
- **Thay thế tại chỗ** hoặc copy.
- **Menu chuột phải:** bôi đen chữ → Services → *Sửa tiếng Anh với EngFix*.
- **Phím tắt** `⌥E` (đổi được) để gọi icon khi nó không tự hiện.
- **Năm engine:** Apple on-device, Groq, Gemini, ChatGPT, Claude.

## Yêu cầu

- macOS 26 trở lên (mới chỉ thử trên macOS 27.2, Apple silicon)
- Xcode có SDK macOS 26 trở lên, để build từ source. Chưa có bản build sẵn.

## Cài đặt

```bash
git clone https://github.com/hopvv/EngFix.git
cd EngFix
./build.sh install
```

Lệnh này build, chép app vào `/Applications` (đè bản cũ nếu có) rồi mở lên. Chỉ muốn build thì chạy `./build.sh`, kết quả ở `build/EngFix.app`.

Lần chạy đầu:

1. **Cấp quyền Accessibility** trong System Settings → Privacy & Security → Accessibility. EngFix cần quyền này để đọc ô đang gõ và thay chữ.
2. Mở **Cài đặt → API key**, dán key của ít nhất một dịch vụ. Bỏ qua bước này nếu dùng Apple on-device.

Nếu máy có chứng chỉ Apple Development hoặc Developer ID, `build.sh` tự dùng nó để ký, nhờ vậy quyền Accessibility được giữ qua các lần build. Không có thì app được ký ad-hoc và có thể phải cấp quyền lại sau mỗi lần build.

## Engine

| Engine | Model | Lấy key | Ghi chú |
|---|---|---|---|
| Apple on-device | Foundation Models | Không cần | Chạy offline, cần Apple Intelligence đã sẵn sàng |
| Groq | `openai/gpt-oss-120b` | [console.groq.com](https://console.groq.com/keys) | Có free tier |
| Gemini | `gemini-3.5-flash-lite`, `gemini-3.8-flash` | [aistudio.google.com](https://aistudio.google.com/apikey) | Có free tier; ở free tier Google được dùng nội dung và có thể có người đọc |
| ChatGPT | `gpt-6-luna` | [platform.openai.com](https://platform.openai.com/account/api-keys) | |
| Claude | Opus 5.5, Sonnet 5.5, Haiku 5.5 | [platform.claude.com](https://platform.claude.com/settings/keys) | Trả phí theo lượng dùng |

Chế độ **Tự động** thử lần lượt Apple → Groq → Gemini → ChatGPT → Claude: bỏ qua engine chưa cài, và chuyển sang engine kế tiếp khi gặp lỗi hoặc hết lượt. Cuối popup luôn ghi engine nào đã xử lý. Muốn chữ không bao giờ rời máy, chọn hẳn **Apple on-device**.

## Riêng tư và bảo mật

- **Không bấm thì không gửi.** Gõ, bôi đen hay nhấn phím tắt chỉ làm icon hiện ra. Chữ chỉ được gửi tới engine khi bấm icon, bấm mục EngFix trong menu chuột phải, hoặc bấm *Thử lại* / *Vẫn gửi* trong popup.
- **Gửi những gì:** đoạn bôi đen; nếu không bôi đen thì cả ô khi ngắn (tới 1.500 ký tự), dài hơn thì đoạn văn có con trỏ.
- **Gửi đi đâu:** thẳng từ máy bạn tới dịch vụ đã chọn. EngFix không có server riêng và không thu thập dữ liệu.
- **Hỏi lại khi nghi có bí mật:** đoạn giống API key, mật khẩu, private key hay số thẻ sẽ bị giữ lại để xác nhận. Phần này chỉ là lưới đỡ, không nhận ra được mọi loại bí mật.
- **API key** được lưu trong Keychain của macOS, không nằm trong source hay file cấu hình.
- EngFix bỏ qua ô mật khẩu, và mặc định không tự hiện icon trong terminal, code editor, app quản lý mật khẩu. Bật/tắt từng app ở menu bar.
- Khi thay chữ, app dùng tạm clipboard rồi trả lại nội dung cũ.

## Hạn chế

- Mới chạy thử với API thật cho Gemini. Các engine còn lại viết theo tài liệu chính thức và chỉ có unit test.
- App dùng WebView hoặc Electron (Microsoft Teams, Google Docs trong trình duyệt...) có thể không cho đọc chữ trực tiếp. Khi đó bôi đen rồi nhấn `⌥E`.
- *Thay thế* dán chữ thuần, nên in đậm, link và @mention trong đoạn đó sẽ mất.

## Phát triển

```bash
swift test                      # unit test
swift scripts/make-icon.swift   # vẽ lại icon
```

- `Sources/EngFixCore`: logic thuần, prompt, nhận diện bí mật, và phần gọi Groq, Gemini, OpenAI, Claude.
- `Sources/EngFix`: Accessibility, cửa sổ, phím tắt, cài đặt.

Khi icon không hiện trong một app nào đó, bật log chẩn đoán (chỉ ghi tên app, loại ô và số ký tự, không ghi nội dung):

```bash
defaults write local.engfix.app debug -bool true
/usr/bin/log stream --predicate 'subsystem == "local.engfix.app"'
```

## Giấy phép

[MIT](LICENSE)
