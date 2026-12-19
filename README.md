# ChatGPTWebV15

Ứng dụng iOS 15+ mở ChatGPT trên web trong WKWebView, có nút cài đặt nổi và
hai chế độ hiển thị **Mobile** / **PC**.

## Tính năng

- **Không bị che bởi tai thỏ:** trang web nằm trọn trong vùng an toàn
  (safe area), thanh menu trên cùng của ChatGPT nằm dưới tai thỏ / Dynamic
  Island và bấm được bình thường.
- **Nút cài đặt nổi:** nút bánh răng luôn rõ, không tự mờ, kéo thả được và
  luôn bị giữ trong vùng an toàn kể cả khi xoay máy.
- **Chế độ Mobile:** nhận diện iPhone như Safari trên điện thoại, giao diện
  mobile gốc của ChatGPT.
- **Chế độ PC:** giả lập trình duyệt Mac (user agent desktop, nền tảng
  macOS, chuột hover/fine-pointer) để ChatGPT hiển thị và cho phép các chức
  năng của web PC, nhưng khung hiển thị vẫn giữ chiều rộng điện thoại và bố
  cục một cột như mobile. Tính năng nào bị ChatGPT khóa theo chiều rộng màn
  hình thật thì vẫn có thể không hiện ở chế độ này.
- **Dot căn giữa:** avatar và nhãn Dot được đưa ra giữa khung chat bằng
  biến đổi riêng hai phần tử đó, không xô lệch cột chat.
- **Đa tài khoản:** mỗi tài khoản là một hồ sơ trình duyệt riêng (phiên
  đăng nhập, cookie, cache và dữ liệu tách hẳn như một máy khác), chuyển
  tài khoản không làm tài khoản cũ bị đăng xuất và quay lại đúng cuộc
  chat đang dở của tài khoản đó. Thêm tài khoản mở thẳng trang đăng nhập
  ChatGPT trong hồ sơ mới. Trên iOS 17+ đăng nhập của tài khoản phụ được
  giữ sau khi đóng app.
- **Chế độ nhẹ:** gập các lượt tin cũ (hiện sẵn 12/20/40 lượt), giảm hiệu
  ứng mờ, tải ảnh chậm, khôi phục nháp và vị trí cuộn nếu iOS đóng tiến
  trình web vì thiếu RAM.
- **Chuyển app:** lưu cuộc chat, nháp và vị trí; quay lại dùng tiếp trang
  cũ nếu còn sống, không tải lại. iOS không cho app web chạy nền vô hạn,
  nên khi thiếu RAM hệ thống vẫn có thể đóng app — lúc đó app khôi phục
  đúng cuộc chat thay vì về trang chủ.
- **Giao diện:** sáng/tối/theo hệ thống (đổi chế độ trang tải lại để
  ChatGPT đổi theo), bảng màu tối xám chuẩn như các app lớn thay vì đen
  tuyền, cỡ chữ 90–120%.
- **Bộ nhớ đệm:** xem dung lượng và xoá cache cho nhẹ app, không xoá đăng
  nhập của bất kỳ tài khoản nào.
- **Đăng nhập:** đăng nhập trực tiếp trên trang, hoặc dán session token
  `__Secure-next-auth.session-token` trong Cài đặt nếu trang đăng nhập bị
  lỗi. Token chỉ lưu trên máy, không gửi cho người khác.
- Sidebar mặc định đóng, hỗ trợ micro/camera/thư viện ảnh khi ChatGPT yêu
  cầu, liên kết ngoài mở bằng Safari.

Chế độ mặc định là **PC** như hành vi bản cũ; đổi trong nút bánh răng →
**Cài đặt** → **Chế độ hiển thị**. Lựa chọn được lưu lại cho lần mở sau.

## Build bằng Codemagic (IPA chưa ký, ký bằng ESign)

1. Codemagic → **Add application** → GitHub → repo
   `kuquan44444-glitch/ChatGPTwebV15`.
2. **Start new build** → Branch `main` → Workflow
   **ChatGPTWebV15 - iOS IPA unsigned (ESign)**.
3. Tải artifact `ChatGPTWebV15-unsigned.ipa`, ký bằng ESign rồi cài.

IPA chưa ký không cài trực tiếp được; phải ký trước khi cài.

## Cấu trúc

- `Downloads/ChatGPTWebV15/ChatGPTWebV15.xcodeproj` — project Xcode
  (target `ChatGPTWebV15`, iOS 15.1+).
- `Downloads/ChatGPTWebV15/ChatGPTWebView/ViewController.swift` — WebView,
  safe area, nút cài đặt nổi, chế độ Mobile/PC, session cookie.
- `Downloads/ChatGPTWebV15/ChatGPTWebView/SettingsViewController.swift` —
  màn hình Cài đặt.
- `codemagic.yaml` — cấu hình build IPA chưa ký.
- `scripts/preflight.py` — kiểm tra nhanh source/config trước khi build.

## Lưu ý

Dự án không dùng API của OpenAI, chỉ mở trang ChatGPT như trình duyệt.
Session token hết hạn theo thời gian; khi bị đăng xuất, lấy token mới và dán
lại trong Cài đặt.
