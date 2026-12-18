# Nhóm 4 – Cảm biến chuyển động

Ứng dụng Flutter đếm bước chân và theo dõi vận động trên Android. Người dùng đặt mục tiêu trong ngày, xem biểu đồ theo giờ và đối chiếu bảy ngày gần nhất. Ứng dụng vẫn lưu bước khi máy tính chưa bật API.

## Bài nộp

| Thành phần | Mở tài liệu |
| --- | --- |
| Mã nguồn Flutter, Kotlin và máy chủ Dart | [Dự án nhom_4](nhom_4/) |
| Slide thuyết trình | [Điện thoại đếm bước như thế nào?](Slides/Nhom4_NguyenLy_10slide.pptx) |
| Tài liệu hướng dẫn | [Đọc PDF](TaiLieu/Huong_dan_Nhom4.pdf) hoặc [tải Word](TaiLieu/Huong_dan_Nhom4.docx) |
| Video demo | [Xem video demo trên YouTube](https://youtu.be/lHc9Zk6vwzY) và [phụ đề tiếng Việt](Video/PhuDe_Nhom4.srt) |

## Chạy ứng dụng

1. Mở thư mục **nhom_4** có tệp **pubspec.yaml** trong Android Studio. Mở Terminal bằng Alt + F12 và chạy `flutter pub get`.
2. Muốn đồng bộ, chạy `dart api/bin/server.dart` trong Terminal. Giữ cửa sổ này mở. Trên máy tính, vào [trang kiểm tra máy chủ](http://localhost:8080/api/health).
3. Chọn điện thoại Android đã kết nối, mở `lib/main.dart` và chạy ứng dụng. Cho phép quyền Hoạt động thể chất khi máy yêu cầu.
4. Chọn **Bắt đầu**, đi bộ và xem số bước. Nhấn **Tạm dừng** trước khi đối chiếu với số đếm tay.

Máy tính và điện thoại cần dùng cùng mạng nội bộ cho phép liên lạc. Khi đổi Wi-Fi, điện thoại Android tìm máy chủ qua UDP 43817. Máy chủ mặc định dùng HTTP 8080. Nếu mất mạng, ứng dụng giữ những ngày chưa gửi và tự thử lại khi mở ứng dụng. [Xem hướng dẫn kết nối](nhom_4/README.md).

## Bản 1.2 xử lý dữ liệu thế nào?

- **Nguồn đếm chính.** Khi thiết bị hỗ trợ Step Counter, thư viện pedometer lấy tổng tích lũy. Ứng dụng chỉ cộng phần tăng so với lần đọc trước trong phiên.
- **Nguồn dự phòng.** Kotlin có thể nhận sự kiện từ Step Detector hoặc Step Counter. Nếu thiếu cảm biến bước, ứng dụng dùng dữ liệu gia tốc từ sensors_plus để phát hiện đỉnh. Chỉ một nguồn cộng bước tại mỗi thời điểm.
- **Phân loại hoạt động.** Ứng dụng dùng trung bình gia tốc đã lọc trên tối đa 100 mẫu gần nhất để ước tính trạng thái đứng yên, đi bộ hoặc chạy.
- **Dữ liệu.** SharedPreferences giữ nhật ký trên điện thoại. Máy chủ Dart lưu lịch sử theo ngày vào tệp JSON. Bản thực hành dùng mã nhận diện chung công khai, chỉ dành cho dữ liệu mẫu trong mạng riêng tin cậy.

## Kết quả và phạm vi kiểm thử

Cả 35 bài kiểm thử tự động đều đạt trên Linux với Flutter 3.50.3 và Dart 3.14.3. Kiểm thử mạng dùng socket UDP và HTTP trên cùng máy. [Xem nhật ký kiểm thử](TaiLieu/Kiem_thu.txt).

Video ghi giao diện Flutter đang chạy với dữ liệu bước và gia tốc mô phỏng. Phần máy chủ là một lần gửi và đọc lại dữ liệu riêng. Để đánh giá độ chính xác trên thiết bị thật, cần so sánh số bước nhận được với số đếm tay. Cách thực hiện có ở trang 4 của tài liệu hướng dẫn.
