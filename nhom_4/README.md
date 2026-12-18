# Nhóm 4 · Cảm biến chuyển động 1.2

Ứng dụng Android đếm bước, ước tính quãng đường và năng lượng, theo dõi mục tiêu, phân loại đứng yên, đi bộ hoặc chạy, hiển thị 24 giờ và lịch sử 7 ngày. Dự án giữ tên nhom_4, mã ứng dụng com.example.nhom_4 và bố cục ba tab của bản 1.1.

Đọc DOC_TRUOC.txt để chuẩn bị trong Android Studio. Dùng cả thư mục dự án mới vì thay đổi liên quan đến Flutter, Kotlin và server. Bản 1.2 dùng giao thức mới để nhận diện server, vì vậy hai đầu cần dùng cùng bản ZIP.

## Cách sử dụng

- Khi đi bộ, bấm **Bắt đầu**. Bấm **Tạm dừng** để dừng nhận bước. **Đặt lại** đưa số hôm nay về 0 và sẽ đồng bộ thao tác này. Nút bút chì dùng để đổi mục tiêu.
- Điện thoại tự lưu sau mỗi 3 giây khi có bước mới và khi tạm dừng. Khi đóng ứng dụng đột ngột, vài bước chưa kịp lưu có thể bị mất. Nếu hệ thống dừng hẳn tiến trình, ứng dụng không tiếp tục theo dõi.
- Khi API vắng mặt, có thể dùng các tab bình thường. Nhật ký giữ những ngày chưa gửi, kể cả sau khi đóng và mở lại. Dữ liệu đang chờ chỉ được đánh dấu xong khi có phản hồi khớp với bản vừa gửi. Nếu hai máy cùng theo dõi một người, không nên ghi vào cùng một server vì dự án được thiết kế cho một người, một điện thoại.
- Dùng **start_api.bat** khi cần đồng bộ. Cách chạy thủ công sau lần chuẩn bị đầu tiên là **dart api/bin/server.dart** từ thư mục dự án. Cổng HTTP mặc định là 8080. Có thể chạy **dart api/bin/server.dart 9000** nếu cần cổng khác. Điện thoại thật sẽ nhận cổng được thông báo khi tìm thấy server. Máy ảo, bản web và tập lệnh dự phòng mặc định dùng 8080.

## Nguồn đếm

| Nguồn hiển thị | Vai trò |
| --- | --- |
| pedometer 4.2.0 | Ưu tiên khi Android có Step Counter và cho phép đọc. Lấy mẫu đầu làm mốc, chỉ cộng phần tăng về sau. |
| Step Detector hoặc Step Counter Android | Kotlin đếm thay nếu thiết bị chỉ có Detector hoặc plugin không trả được dữ liệu. |
| sensors_plus | Đọc gia tốc kế thường và ước tính trọng lực để giảm phụ thuộc vào cảm biến gia tốc tuyến tính. Tín hiệu dùng để phân loại hoạt động, chỉ cộng bước khi hai nguồn trên không khả dụng. |

StepService duy trì thông báo theo dõi khi dùng phần cứng. Khi pedometer đang đọc, dịch vụ không đăng ký thêm bộ đếm. Cơ chế đánh dấu phiên loại bỏ sự kiện của phiên cũ. Nếu plugin báo lỗi hoặc không có mẫu đầu sau nhiều đỉnh chuyển động, ứng dụng thử nguồn thay thế. Điện thoại thiếu tất cả cảm biến sẽ hiện hướng dẫn thay vì tự tạo bước.

Gia tốc kế có thể hiện một giá trị nhỏ khi đặt yên. Bộ đếm dự phòng lọc tín hiệu, tìm đỉnh trong khoảng trên 1,3 đến 12 m/s², chỉ nhận lại sau khi tín hiệu thấp hơn 1,05 m/s² và cách lần trước tối thiểu 220 ms. Lắc máy có thể tạo bước giả. Mốc thử 0,7 m và 0,04 kcal mỗi bước chỉ là ước tính.

## Đổi mạng và đồng bộ

1. Khi mở ứng dụng, trở lại màn hình hoặc Android báo thay đổi mạng, điện thoại tìm máy chủ. Chu kỳ thử lại là 20 giây khi ứng dụng ở phía trước. Có thể nhấn nút đồng bộ để thử sớm hơn.
2. Điện thoại phát yêu cầu tìm dịch vụ của nhóm trên UDP 43817. Phản hồi chứa mã phiên, cổng HTTP và chữ ký. Điện thoại dùng địa chỉ nguồn của gói trả lời rồi kiểm tra /api/health. Không quét dải IP và không lưu cố định IP Wi-Fi cũ.
3. Lịch sử và dữ liệu ngày được trao đổi qua HTTP. API vẫn hỗ trợ GET /api/health, GET /api/history với from và to tùy chọn, GET hoặc PUT /api/steps/YYYY-MM-DD. Bản ghi dùng date, steps, goal, hourly với 24 số nguyên không âm. Lịch sử máy chủ nằm ở api/data/steps.json.
4. Giao diện tiếp tục dùng dữ liệu cục bộ trong lúc chờ. Nhật ký đọc khóa cũ của bản 1.1. Khi dữ liệu trên server cao hơn và điện thoại có bước chưa gửi, ứng dụng giữ số cao hơn theo giờ để hạn chế trùng, trừ trường hợp người dùng đã đặt lại. Đây là quy tắc cho một thiết bị, không thể khôi phục chính xác hai chuỗi bước độc lập của cùng một giờ.
5. Bản Android thật tự tìm máy chủ qua LAN. Máy ảo Android dùng địa chỉ cầu nối máy chủ của trình giả lập. Web dùng máy chủ của trang trên cổng 8080, có thể cần HTTPS để đọc chuyển động. Trên iOS và các kết nối đặc biệt, có thể cấu hình API_BASE_URL thủ công. Tính năng tự tìm qua Wi-Fi trong bản này tập trung vào Android.

## Khi API chưa xuất hiện

- Mở **http://localhost:8080/api/health** trên máy tính. Nếu trình duyệt từ chối, kiểm tra cửa sổ start_api.bat. Nếu cổng đã được dùng, kiểm tra có đang mở server cũ hay không. Không chạy hai server trên cùng cổng.
- Đảm bảo hai máy cùng mạng nội bộ tin cậy. Chỉ cho phép Dart qua tường lửa trên mạng riêng tin cậy khi Windows hỏi. Cần lưu lượng UDP 43817 và TCP 8080 đến máy tính. Không tắt toàn bộ tường lửa. Wi-Fi khách hoặc Wi-Fi trường có thể cô lập thiết bị dù tên Wi-Fi giống nhau.
- Có thể dùng điểm phát cá nhân cho phép hai máy liên lạc. Nếu một điện thoại đã kết nối gỡ lỗi với Android Studio của mình, có thể mở **KET_NOI_DU_PHONG.bat** để chuyển cổng 18080 trên điện thoại đến 8080 trên PC qua ADB có sẵn. Chỉ dùng với máy tính tin cậy. Khi UDP không tìm thấy máy chủ, ứng dụng thử đường dự phòng này. Có thể cần mở lại tập lệnh nếu kết nối gỡ lỗi bị ngắt. Tập lệnh không cài ứng dụng.
- URL /api/health được phép xem để kiểm tra. Với các đường dẫn dữ liệu, ứng dụng ký yêu cầu và kiểm tra phản hồi. Có thể kiểm tra GET /api/history bằng trình duyệt trên chính máy chạy API qua localhost. Truy cập dữ liệu trực tiếp từ điện thoại bằng trình duyệt có thể nhận 403.
- Bản nộp dùng mã nhận diện công khai cho buổi thực hành. Mã này không xác thực từng cá nhân. Chỉ dùng dữ liệu minh họa. Có thể đặt cùng giá trị riêng cho NHOM4_PAIR_KEY ở cả ứng dụng và máy chủ khi biên dịch. Không đưa giá trị riêng lên GitHub. Chữ ký không mã hóa nội dung HTTP. Chỉ chạy trên mạng riêng tin cậy và không công khai cổng ra Internet.

## Kiểm tra trước khi trình bày

1. Đặt máy yên trong 30 giây và ghi số bước đầu. Đi 20 bước, chờ một lúc để cảm biến trả số rồi so sánh. Mẫu đầu của một phiên chỉ để lấy mốc.
2. Tạm dừng, đi thêm vài bước, sau đó bắt đầu lại. Kiểm tra ứng dụng không cộng toàn bộ tổng từ lúc điện thoại khởi động.
3. Tắt server, tiếp tục đi và tạm dừng. Mở lại ứng dụng để kiểm tra lịch sử.
4. Chuyển cả điện thoại và PC sang Wi-Fi khác, mở server 1.2 và nhấn đồng bộ. So sánh số bước trong ứng dụng với http://localhost:8080/api/history trên PC.
5. Chạy KIEM_TRA.bat khi muốn kiểm tra mã nguồn. Xem thư mục kiem_thu để biết kết quả và giới hạn đã kiểm tra.

