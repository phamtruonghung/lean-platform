# 07 · Sản xuất

Nhóm **Sản xuất** có hai việc. Việc quan trọng nhất trong ngày trên sàn là **bàn giao
ca**: ca trước nói cho ca sau biết điều gì khác so với bình thường, và ca sau **xác nhận**
là đã nghe. Việc thứ hai là **Sản lượng**: mỗi người quét nhãn thùng và nhãn bao của mình
để Nền tảng ghi nhận công sức lao động của chính người đó.

**Một câu phải nói trước.** Nền tảng giữ **đúng một bản bàn giao cho mỗi Bộ phận, mỗi
lượt ca** — không phải mỗi người một bản. Nếu hai người cùng mở, họ đang sửa **cùng
một bản**.

---

![Sơ đồ 8 — Bàn giao ca: một bản cho mỗi Bộ phận, mỗi ca](images/08-ban-giao-ca.png)

***Sơ đồ 8.** Ba thời điểm: ca trước viết, gửi (chốt), ca sau xác nhận. Một Hành động
đang mở mà không được chuyển tiếp, giao lại hay đóng thì bản bàn giao không gửi được.*

---

## Chọn Bộ phận

| Hạng mục | Nội dung |
| --- | --- |
| **Công việc** | Mở bảng của một Bộ phận: chọn nó trong cây Đơn vị tổ chức — màn hình **Bàn giao ca**, `/production`. Phiếu 07.1. |
| **Ai thao tác được** | `PRD_HANDOVER_DISPLAY` — **mọi vai trò**. Phiếu này chỉ đọc. |
| **Vật tư, dữ liệu có trước** | Nhà máy có cây Đơn vị tổ chức (nhóm Nhân sự sở hữu), và Bộ phận cần mở đã có ca được xếp cho ngày hôm nay. |
| **Công cụ** | Ô **Nhà máy** (chỉ hiện khi Nền tảng có nhiều hơn một cơ sở); cây Đơn vị tổ chức với mũi tên **Mở rộng** / **Thu gọn** từng nhánh; dòng **Bộ phận** là dòng duy nhất bấm được. |
| **An toàn** | Không có thao tác ghi ở phiếu này. Một dòng không phải Bộ phận in tên kèm **loại đơn vị** và **không bấm được** — đó là thiết kế, không phải lỗi tài khoản. |
| **Thiết bị đào tạo** | Ảnh 07.1 |
| **Chủ tài liệu · Rev · Ngày · Trang** | Ban Lean Nền tảng · Rev 2 · 2026-11-15 · 07.1 |

| Các bước chính | Điểm then chốt | Vì sao | Minh hoạ |
| --- | --- | --- | --- |
| **1.** Chọn **Nhà máy**, nếu màn hình có ô này | [Dễ] Ô **Nhà máy** chỉ hiện khi Nền tảng có nhiều hơn một cơ sở | Nhà máy một cơ sở không có gì để chọn, nên đừng để người học đi tìm một ô không có | Ảnh 07.1 |
| **2.** Mở các nhánh bằng mũi tên cho tới dòng **Bộ phận** | [Hỏng] Chỉ dòng **Bộ phận** bấm mở được; dòng cấp trên in thêm **loại đơn vị** sau tên và chỉ mở/đóng nhánh | Người mới bấm vào tên một xưởng rồi kết luận "không có quyền" — nó chỉ là một nhánh, không phải một màn hình | Ảnh 07.1 |
| **3.** Bấm tên **Bộ phận** | [Dễ] Bảng mở ở **Ngày sản xuất** hôm nay; đổi ngày ở phiếu 07.2 | Bàn giao là việc của hôm nay; mở sẵn một ngày khác chỉ tổ mở nhầm ca | — |

![Ảnh 07.1 — Màn hình Bàn giao ca: chọn một Bộ phận trong cây](images/screens/07-1-chon-bo-phan.png)

***Ảnh 07.1.** Chọn một Bộ phận trong cây để mở bảng của nó — cây này là cây Đơn vị tổ chức, dùng chung với nhóm Nhân sự.*

---

## Bảng của một Bộ phận

| Hạng mục | Nội dung |
| --- | --- |
| **Công việc** | Nhìn cả ngày của một Bộ phận: mọi ca, bàn giao của mỗi ca, vị trí của ca đang chạy, và máy của từng ca — màn hình **Bảng của một Bộ phận**, `/production/sections/:orgUnitId/board`. Phiếu 07.2. |
| **Ai thao tác được** | Đọc: `PRD_HANDOVER_DISPLAY` — mọi vai trò. Nút **Xác nhận**: `PRD_HANDOVER_ACKNOWLEDGE`. |
| **Vật tư, dữ liệu có trước** | Ca đã được xếp cho ngày sản xuất đó; muốn xác nhận thì ca trước phải đã **gửi** bàn giao. |
| **Công cụ** | Bốn ô đếm phía trên các ca, in bằng tiếng Anh: **Shifts**, **No handover**, **Unacknowledged**, **Late**; ô **Ngày sản xuất**; mỗi ca một dòng **Ca {bắt đầu}–{kết thúc}** kèm chip trạng thái bàn giao, chip **Trễ** và các chip ngoại lệ; thanh vị trí ca và câu bên dưới; các ô máy mang **mã**, tên và trạng thái bằng chữ; nút mở bàn giao và nút **Xác nhận**. |
| **An toàn** | Ba chip ngoại lệ là ba tình trạng khác nhau — **Không có bàn giao**, **Chưa xác nhận**, **Sửa sau khi xác nhận**. Đọc chúng trước khi kết luận ca đó đã bàn giao xong. |
| **Thiết bị đào tạo** | Ảnh 07.2 |
| **Chủ tài liệu · Rev · Ngày · Trang** | Ban Lean Nền tảng · Rev 2 · 2026-11-15 · 07.2 |

| Các bước chính | Điểm then chốt | Vì sao | Minh hoạ |
| --- | --- | --- | --- |
| **1.** Chọn **Ngày sản xuất** | [Hỏng] **Ngày sản xuất** không phải ngày dương lịch: ca đêm thuộc về ngày sản xuất của nó | Mở nhầm ngày là mở nhầm ca, và mọi bước sau đó nói về ca của ngày khác | Ảnh 07.2 |
| **2.** Đọc từng dòng ca: giờ ca, chip trạng thái bàn giao, **Trễ**, và chip ngoại lệ | [Hỏng] Ba ngoại lệ nghĩa ba chuyện: **Không có bàn giao** (chưa ai viết), **Chưa xác nhận** (đã gửi, ca sau chưa nhận), **Sửa sau khi xác nhận** (đã nhận rồi mà bản bị sửa) | Người đào tạo đi kiểm một chuyện, và ba chip dẫn tới ba người khác nhau | Ảnh 07.2 |
| **3.** Đọc thanh vị trí ca và câu bên dưới | [Dễ] Câu dưới thanh đọc theo đồng hồ của chính máy bạn đang cầm — **{…} in · {…} to go**, **Starts in …** hoặc **Ended … ago** | Biết mình đang ở đâu trong ca là biết còn bao lâu trước khi phải bàn giao | Ảnh 07.2 |
| **4.** Đọc các ô máy của ca: mã, tên và trạng thái bằng chữ | [Hỏng] Màu chỉ nhóm trạng thái; **chữ** mới nói trạng thái — **Đang chạy**, **Chạy thủ công**, **Chờ**, **Dừng máy**, **Bảo trì**, **Vệ sinh**, **Đổi sản phẩm**, **Cô lập** | Đọc màu là đoán: một ô đỏ có thể là **Dừng máy** hoặc **Cô lập**, và hai chuyện đó cần hai người khác nhau | Ảnh 07.2 |
| **5.** Bấm nút mở bàn giao của ca | [Dễ] Nhãn in bằng tiếng Anh và đổi theo trạng thái: **Write the handover** (chưa có), **Continue the handover** (bản nháp), **Open the handover** (đã gửi) | Nói trước nhãn tiếng Anh để người học không dừng lại giữa buổi vì một nút lạ | — |
| **6.** Bấm **Xác nhận** — chỉ hiện khi bàn giao đã **gửi** | [An toàn] Nút **Xác nhận** chỉ hiện với bàn giao **Đã gửi**; bản nháp không xác nhận được | Xác nhận một bản nháp là nhận trách nhiệm cho một bản mà ca trước còn đang viết | — |

![Ảnh 07.2 — Màn hình Bảng của một Bộ phận](images/screens/07-3-bang-cua-mot-bo-phan.png)

***Ảnh 07.2.** Cả ngày của một Bộ phận: số ca, số bàn giao, số chưa xác nhận và số trễ — chip **Trễ** và câu **xác nhận {…} sau khi ca bắt đầu** là cờ vàng của người đào tạo.*

---

## Viết và gửi bàn giao

| Hạng mục | Nội dung |
| --- | --- |
| **Công việc** | Điền bản bàn giao của ca mình — máy nào đang ở trạng thái gì, điều gì khác thường, việc gì còn mở, ca sau phải để ý gì — rồi **gửi**. Màn hình **Bàn giao ca · {Bộ phận}**, `/production/sections/:orgUnitId/handover/:shiftInstanceId`. Phiếu 07.3. |
| **Ai thao tác được** | Ghi và gửi: `PRD_HANDOVER_WRITE`. Đọc: `PRD_HANDOVER_DISPLAY` — mọi vai trò. |
| **Vật tư, dữ liệu có trước** | Ca đã được xếp; dữ liệu **dừng máy** của ca đã có (quyết định danh sách máy); các Hành động đang mở của Bộ phận đã nêu. |
| **Công cụ** | Năm khối theo đúng thứ tự trên màn hình: **Các số liệu ca đã chốt**, **Máy**, **Điểm thay đổi**, **Hành động chuyển tiếp**, **Bằng chứng bàn giao**; nút **Gửi bàn giao**; panel đỏ **Chưa gửi được bản bàn giao này**. |
| **An toàn** | **Hành động chuyển tiếp không được bỏ trống.** Một Hành động đang mở mà không được chuyển tiếp, giao lại hay đóng thì bản bàn giao **không gửi được** — đây là lý do bản bàn giao tồn tại. |
| **Thiết bị đào tạo** | Ảnh 07.3 |
| **Chủ tài liệu · Rev · Ngày · Trang** | Ban Lean Nền tảng · Rev 2 · 2026-11-15 · 07.3 |

| Các bước chính | Điểm then chốt | Vì sao | Minh hoạ |
| --- | --- | --- | --- |
| **Chung** | [Hỏng] Một Bộ phận có **một** bản bàn giao cho mỗi ca, không phải mỗi người một bản | Hai người cùng mở là hai người đang sửa cùng một bản — người thứ hai ghi đè dòng của người thứ nhất | Ảnh 07.3 |
| **1.** Đọc khối **Các số liệu ca đã chốt** | [Hỏng] Ô nào server không có số thì in **—** kèm lý do ngay dưới ô; đó không phải số 0 | Ghi 0 cho một số chưa có là bịa một con số mà cả nhà máy sẽ đọc và tin | Ảnh 07.3 |
| **2.** Với mỗi dòng trong khối **Máy**: chọn **Trạng thái** — **Đang chạy**, **Chạy thủ công**, **Chờ**, **Dừng máy**, **Bảo trì**, **Vệ sinh**, **Đổi sản phẩm**, **Cô lập** | [Hỏng] Chip **Chưa có dòng nào** nghĩa là máy đã dừng trong ca này mà ca chưa giải thích; máy chạy bình thường thì không có dòng nào | Danh sách máy do dữ liệu dừng máy của ca quyết định — không ai phải điểm danh từng máy mỗi ca | Ảnh 07.3 |
| **3.** Ghi **Ghi chú** khi trạng thái không phải đang chạy bình thường | [An toàn] Ô ghi chú mang dòng **Bắt buộc: nêu vì sao máy không chạy bình thường**; thiếu lý do thì bản bàn giao không gửi được | Một dòng "Dừng máy" không có lý do là một câu hỏi mà ca sau phải đi hỏi người đã về | Ảnh 07.3 |
| **4.** Chọn **Bất thường** (**Không thấy gì** hoặc một trong bảy loại), ghi **Điều ca sau phải theo dõi**, bật **Đã đi kiểm tra**, rồi bấm **Ghi dòng** | [Dễ] Nút chỉ bấm được sau khi đã chọn **Trạng thái**, và dòng đã lưu đổi nhãn thành **Lưu dòng** | Lưu từng dòng ngay là mất điện hay hết ca giữa chừng cũng không mất việc đã ghi | — |
| **5.** Khối **Điểm thay đổi**: bật **Ca này không có điểm thay đổi**, hoặc thêm từng điểm theo **Chiều** (**Con người**, **Máy**, **Vật tư**, **Phương pháp**) với **Khác ở chỗ nào** và **Điều ca sau phải để ý**, rồi bấm **Thêm điểm thay đổi** | [Hỏng] Phải trả lời **một trong hai**: bật ô, hoặc thêm ít nhất một điểm. Bỏ trống cả hai thì khối này bị tính là chưa trả lời | Không ai ghi gì thì ca sau không biết là "không có gì khác" hay "chưa ai điền" | — |
| **6.** Khối **Hành động chuyển tiếp**: mỗi Hành động đang mở, chọn **Phương án xử lý** — **Chuyển tiếp**, **Giao lại** (kèm **Người phụ trách mới**) hoặc **Đã đóng** (kèm **Điều gì đã đóng nó**) — rồi bấm **Ghi nhận phương án xử lý** | [An toàn] Ba phương án đòi ba bằng chứng khác nhau: giao lại phải nêu người, đóng phải nêu điều gì đóng nó. Hành động đang mở mà chưa có phương án thì bản bàn giao không gửi được | Bàn giao là chỗ duy nhất việc đang mở buộc phải có người nhận, nên không có việc nào rơi giữa hai ca | — |
| **7.** Khối **Bằng chứng bàn giao**: bật **Đã đi kiểm tra chung**, ghi **Hạng mục quan trọng**, chọn **Sai khác so với bàn giao chuẩn** (**Không**, **Muộn**, **Một phần**, **Không có Tổ trưởng ca sau**), rồi bấm **Lưu bằng chứng** | [Dễ] Đây là ô ghi lại cách hai ca **thực sự** bàn giao, không phải cách đúng — chọn **Không** khi mọi thứ diễn ra bình thường | Một buổi bàn giao chuẩn không có bằng chứng thì không phân biệt được với một buổi bàn giao qua điện thoại | — |
| **8.** Bấm **Gửi bàn giao** | [An toàn] Còn thiếu gì thì panel **Chưa gửi được bản bàn giao này** liệt kê từng dòng: máy nào thiếu lý do, dòng nào thiếu tham chiếu, khối nào chưa trả lời, Hành động nào chưa có phương án | Đọc hết danh sách rồi mới sửa: sửa một dòng rồi gửi lại là gặp dòng tiếp theo, và ca sau chờ | — |

![Ảnh 07.3 — Màn hình Bàn giao của một ca](images/screens/07-1-ban-giao-mot-ca.png)

***Ảnh 07.3.** Bản bàn giao của ca đang mở: phần **Máy**, **Điểm thay đổi**, **Hành động chuyển tiếp**, **Bằng chứng bàn giao** — điền theo đúng thứ tự này.*

**Sửa sau khi đã gửi.** Một bản đã gửi in chip **Phiên bản {n}**; sửa nó tạo **phiên bản
mới**, phải ghi **Sai khác so với bàn giao chuẩn**, và bản gốc vẫn nằm trong lịch sử —
số liệu bên trong **Các số liệu ca đã chốt** thì đã chốt tại thời điểm gửi và không đổi
nữa.

---

## Xác nhận bàn giao

| Hạng mục | Nội dung |
| --- | --- |
| **Công việc** | Ca sau nói rõ: tôi đã đọc bàn giao của ca trước, và mỗi điều ca trước dặn theo dõi thì tôi thấy gì — hộp thoại **Xác nhận bàn giao**, `/production/sections/:orgUnitId/board/acknowledge/:handoverId`. Phiếu 07.4. |
| **Ai thao tác được** | `PRD_HANDOVER_ACKNOWLEDGE` — **mọi vai trò**. |
| **Vật tư, dữ liệu có trước** | Bàn giao của ca trước đã **gửi** (chip **Đã gửi** trên bảng Bộ phận). |
| **Công cụ** | Câu **Bạn đang nhận {Bộ phận} và ca {…}**; khối **Mỗi lượt theo dõi cho thấy gì** với ô **Đã thấy** và ô **Ghi chú (không bắt buộc)** cho từng điểm; ô **Ghi chú về bàn giao (không bắt buộc)**; hai nút **Huỷ** và **Xác nhận**. |
| **An toàn** | Xác nhận **không phải** thủ tục: nó gắn tên bạn vào việc đã đọc, tại một thời điểm. Đọc câu **Bạn đang nhận …** trước khi bấm. |
| **Thiết bị đào tạo** | Ảnh 07.4 |
| **Chủ tài liệu · Rev · Ngày · Trang** | Ban Lean Nền tảng · Rev 2 · 2026-11-15 · 07.4 |

| Các bước chính | Điểm then chốt | Vì sao | Minh hoạ |
| --- | --- | --- | --- |
| **1.** Đọc câu đầu: **Bạn đang nhận {Bộ phận} và ca {…}** | [An toàn] Đọc câu đó: sai ca là nhận trách nhiệm cho ca của người khác | Người nhận trách nhiệm là người đã xác nhận, không phải người đã gửi | Ảnh 07.4 |
| **2.** Với mỗi điểm thay đổi: đọc **Theo dõi: {…}**, chọn **Đã thấy** — **Đạt**, **Cần lưu ý** hoặc **Chưa chạy** | [Hỏng] Để nguyên **Chưa trả lời** nghĩa là **không có kết quả**, không phải "đạt" | Bằng chứng duy nhất rằng bạn đã thực sự theo dõi là kết quả của từng lượt, không phải cái nút đã bấm | — |
| **3.** Ghi **Ghi chú** cho lượt nào cần, và **Ghi chú về bàn giao** nếu có gì muốn nói thêm | [Dễ] Ô ghi chú từng lượt nằm ngay dưới ô **Đã thấy** của lượt đó | Một chữ "Cần lưu ý" không nói được là lưu ý điều gì | — |
| **4.** Bấm **Xác nhận** | [Dễ] Nút đổi thành **Đang xác nhận…** trong lúc gửi. Ca trước khai **không có điểm thay đổi** thì hộp thoại nói rõ, và bạn vẫn xác nhận được | Không có gì để theo dõi không phải là không có gì để xác nhận | — |

![Ảnh 07.4 — Hộp thoại Xác nhận bàn giao](images/screens/07-1-xac-nhan-ban-giao.png)

***Ảnh 07.4.** Câu đầu nói bạn đang nhận Bộ phận và ca nào; mỗi điểm thay đổi một lượt theo dõi, và **Ghi chú về bàn giao** là chỗ nói thêm.*

---

## Sản lượng

**Mở ở đâu.** Menu chính, nhóm **Sản xuất**, mục **Sản lượng** (bên cạnh **Bàn giao ca**).
Bạn không cần biết "lượt ca" hay Bộ phận là gì: màn hình tự mở ở **hôm nay**, **Bộ phận của
bạn** và **ca đang chạy**. Chỉ khi không có ca nào đang chạy thì mới hiện ô chọn ca.

**Sản lượng ghi cho người làm ra nó.** Mỗi thùng và mỗi bao được ghi cho một **Nhân viên**.
Nếu Tài khoản của bạn đã gắn với hồ sơ Nhân viên của bạn, Nền tảng tự ghi cho bạn. Nếu
Tài khoản chưa gắn, màn hình sẽ **hỏi bạn là ai**: bạn chọn tên mình trong danh sách Nhân viên
của Bộ phận rồi mới quét được. Tài khoản đã quét vẫn được lưu lại để đối chiếu — "ai bấm"
và "sản lượng của ai" là hai thông tin khác nhau.

| Bước | Việc bạn làm | Vì sao |
| --- | --- | --- |
| **1.** Bấm **Quét nhãn thùng** và hướng camera vào nhãn của thùng | Thùng mới mở, ghi cho bạn, số bao cần có tính từ số lượng in trên nhãn | Thùng 1 800 cái, mỗi bao 100 cái, là 18 bao |
| **2.** Bấm **Quét nhãn bao** cho từng bao bỏ vào thùng | Mỗi bao được cộng vào thùng **của bạn**, cùng mã và lô | Một bao chỉ vào thùng của chính người quét |
| **3.** Xem **Thùng của tôi** | Mỗi thùng hiện tiến độ bao, ví dụ **12/18**; đủ bao thì thùng tự hoàn tất | Biết còn thiếu bao nào |
| **4.** Xem **Tổng của tôi** | Số **cái**, số **bao**, số **thùng** của bạn trong ngày | Chỉ tính phần bạn làm, không tính của đồng nghiệp |

**Mỗi nhãn có hai mã DataMatrix — quét từng mã một.** Nhãn thùng và nhãn bao đều có **mã hàng**
(DataMatrix lớn: mã, lô, số lượng) và **mã bao** (DataMatrix nhỏ: số seri). Nhãn chỉ tính là xong
khi **đủ cả hai mã**, và thùng chỉ xong khi đủ hết nhãn của các bao. Bạn không cần giữ máy đứng yên
để đọc cả hai cùng lúc:

1. Màn hình hiện **BƯỚC 1/2 — quét mã hàng (DataMatrix lớn)**: hướng camera vào mã lớn.
2. Khi đọc được, màn hình giữ lại mã đó và hiện dòng **Đã đọc mã hàng: mã · lô · SL**, rồi chuyển
   sang **BƯỚC 2/2**: **xê máy sang mã bao** (DataMatrix nhỏ), cách nhãn khoảng 15–20 cm.
3. Đọc được mã thứ hai thì nhãn được ghi ngay. **Chờ dấu tích / cập nhật bộ đếm rồi mới sang bao
   tiếp theo** — nhãn kế tiếp lại bắt đầu từ Bước 1/2.
4. Trong phiên quét thùng, bộ đếm hiện **n / số bao cần** (ví dụ **7 / 18 bao**). Thùng chỉ đóng khi
   hệ thống báo đủ số bao in trên nhãn thùng, không phải khi bạn đã quét "đủ lần".

Nếu bạn bắt đầu bằng mã nhỏ trước cũng được: màn hình giữ mã đó và xin mã lớn ở Bước 2/2; kết quả
giống nhau. Nếu cả hai mã cùng đọc được trong một lần thì nhãn xong ngay, không cần hai bước.

**Mã đã đọc chỉ được giữ 45 giây.** Quá 45 giây mà chưa đọc được mã còn lại, màn hình báo
**"Hết thời gian giữ mã hàng — quét lại nhãn này từ đầu."** (nếu đang giữ mã lớn) hoặc
**"Hết thời gian giữ mã bao — quét lại nhãn này từ đầu."** (nếu đang giữ mã nhỏ), và nhãn quay về Bước 1/2. Việc này để
mã của bao này không bao giờ ghép nhầm với mã của bao khác. Cứ quét lại nhãn từ đầu.

**Quét bằng máy quét thay vì camera.** Phía trên hai nút quét có ô **Đầu đọc** với hai lựa chọn: **Camera** (mặc định) và **Máy quét**. Chọn **Máy quét** nếu bạn có máy quét mã vạch cầm tay (USB hoặc Bluetooth): bấm quét như thường, màn hình hiện một ô nhập mã thay cho khung camera, và mỗi lần bóp cò máy đọc một mã — vẫn quét từng mã một, mã hàng rồi mã bao, trong 45 giây như trên; bộ đếm, thông báo từ chối và nút **Hủy quét** không đổi. Lựa chọn được **nhớ theo từng thiết bị**, lần sau không phải chọn lại. Việc ghép máy quét Bluetooth do điện thoại hay máy tính làm, trong phần cài đặt Bluetooth/USB của chính thiết bị — Nền tảng không ghép giúp. Điện thoại dùng máy quét Bluetooth cũng làm y như vậy. Máy quét phải ở chế độ **bàn phím (HID)**; máy chỉ có chế độ cổng COM thì đổi sang HID bằng mã cài đặt của máy. Nếu ô nhập mã mất con trỏ, màn hình báo rõ — chạm vào khung để quét tiếp. Dùng máy quét thì không cần camera hay quyền camera, và không có gợi ý hắt đèn.

**Nhãn bóng bị hắt đèn.** Nhãn dán trên bao bóng dễ phản chiếu ánh đèn. Nếu khoảng 8 giây chưa đọc
thêm được mã nào, màn hình gợi ý: **nghiêng máy 30–45° hoặc đổi hướng đèn**. Nếu điện thoại có đèn
pin, nút **Bật đèn** ở góc dưới bên phải khung camera (bấm lại là **Tắt đèn**). Điện thoại không có đèn
thì không có nút này.

**Âm báo khi quét — không cần nhìn màn hình.** Mỗi lúc trong lúc quét có một tiếng riêng: **một
tiếng bíp ngắn** là đã giữ một mã; **hai nốt đi lên** là xong một tem (đủ cả hai mã); **ba nốt**
là thùng đã đủ bao và được đóng. **Một tiếng thấp, trầm** nghĩa là nhãn bị từ chối hoặc đã hết
thời gian giữ mã — đọc dòng chữ trên màn hình để biết lý do. Điện thoại Android còn **rung** theo
từng tiếng; iPhone không rung được từ trình duyệt. Nút **hình cái loa** ở góc khung quét tắt cả
tiếng lẫn rung, **chỉ trong lần quét đó**: mở lần quét mới thì âm báo lại bật. Tắt âm không ảnh
hưởng gì đến các dòng chữ hướng dẫn.

**Hai cửa quét không lẫn nhau.** Số lượng in trên nhãn quyết định nhãn đó là thùng hay bao:
nhãn **từ 100 cái trở xuống là nhãn bao**, nhãn **lớn hơn 100 cái là nhãn thùng**. Quét nhãn bao
ở cửa **Bắt đầu quét thùng** thì màn hình báo ngay trong phiên quét "Tem này là tem bao … hãy quét
tem thùng" và không ghi gì cả — nhãn đó vẫn quét được như một bao. Ngược lại, nhãn thùng quét
ở cửa bao bị từ chối vì lớn hơn một bao.

**Loại bao (big box).** Trên nút quét có ô **Loại bao**: mặc định là **Bao thường (100 pcs)**.
Với hàng big box (hay full box), chọn **Big box / Full box** *trước khi* quét nhãn thùng: mỗi
thùng chỉ có **một bao** và bao đó chứa đúng số cái in trên nhãn thùng, nên thùng hoàn tất sau
bao đầu tiên. Nhãn bao của big box phải ghi đúng số lượng của thùng, nếu không sẽ bị từ chối.
Nền tảng không tự đoán loại bao từ nhãn — bạn chọn, và thùng big box có dấu **Big box** trong
danh sách. Thùng 100 cái không hợp lệ kể cả khi chọn big box.

**Khi bị từ chối.** Quét nhãn bao mà bạn **chưa mở thùng của mình** cho mã và lô đó thì
nhận thông báo "bạn chưa có thùng đang mở": hãy quét nhãn thùng trước. Nền tảng không bao giờ
tự bỏ bao của bạn vào thùng của người khác. Một nhãn đã quét rồi thì bị từ chối và cho biết đã
quét lúc nào.

**Tab "Tổng theo người" (giám sát).** Tab thứ hai trên cùng màn hình: mỗi Nhân viên một dòng
— số **cái**, **bao**, **thùng** — cho ngày (hoặc ca) đang chọn. Nút **Xuất CSV** tải đúng
những số đó để gửi bộ phận lương. Những dòng cũ chưa xác định được người làm (lưu trước khi
có tính năng này) **không** nằm trong các dòng theo người mà được báo riêng là "chưa gắn người".
Ai xem được tab này do mã quyền và Đơn vị tổ chức quyết định, như phần còn lại của Sản xuất.

Đường vào cũ — nút khai báo sản lượng (**Declare output**) trên dòng ca ở bảng Bộ phận — vẫn dùng được.

---

## Bảng tóm tắt phần Sản xuất

| Việc | Mọi vai trò | Người vận hành | Giám sát | Kỹ sư | Quản lý | Quản trị viên |
| --- | :-: | :-: | :-: | :-: | :-: | :-: |
| Xem bảng Bộ phận, xem bàn giao | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Xác nhận bàn giao của ca trước | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |
| Viết và gửi bàn giao của ca mình | ✓ | ✓ | ✓ | ✓ | ✓ | ✓ |

**Toàn bộ ba mã quyền Sản xuất nằm trên cả sáu vai trò** — Sản xuất là nhóm mở nhất
trong Nền tảng. Cái chặn là **Đơn vị tổ chức**: bạn chỉ bàn giao được cho Bộ phận mà
Tài khoản của bạn nằm trong phạm vi.
