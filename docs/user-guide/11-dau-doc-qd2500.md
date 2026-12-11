# 11 · Đầu đọc mã vạch QD2500

Chương này dành cho **giám sát đứng tại chỗ đầu đọc**: cài đặt đầu đọc có dây Datalogic
QuickScan **QD2500** cho màn hình **Sản lượng** (chương [07](07-san-xuat.md#sản-lượng)), đọc
những dòng chữ và âm báo mà ứng dụng trả lại, và biết lỗi nằm ở đầu đọc hay ở ứng dụng.

**Máy dùng ở đây.** QD2500 có dây, cắm cổng USB-B của đầu đọc vào bộ chia (hub) USB-C của
điện thoại Android. Với điện thoại, đầu đọc là **một bàn phím USB**: mỗi lần đọc, nó "gõ"
mã vào ô đang chọn. Tốc độ bàn phím đặt **USB Keyboard Speed = 1 ms**. Đầu đọc **Bluetooth**
là một kiểu máy khác và **không nhanh hơn** — đừng đổi sang Bluetooth để chữa chậm.

**Mã cài đặt.** Các mã vạch cài đặt in trong sách *QuickScan 2500 Product Reference Guide*
(PRG) của Datalogic. Tài liệu này **không đính kèm** sách đó. Cần tờ mã cài đặt: hỏi nhóm
Lean để lấy **tờ mã cài đặt đã in** (nhóm Lean giữ sẵn các trang đã chọn). Quét mã trên
tờ in bằng chính đầu đọc, từng mã một.

---

## Cài đặt đầu đọc

| Hạng mục | Nội dung |
| --- | --- |
| **Công việc** | Đặt đầu đọc về cấu hình **bóp cò, đọc nhiều mã trên một tem, tắt Code 128** — cấu hình đang chạy được hôm nay. Phiếu 11.1. |
| **Ai thao tác được** | Người đứng tại đầu đọc; không cần mã quyền của Nền tảng. Dùng màn hình **Sản lượng** thì cần `PRD_OUTPUT_CHANGE` (chương 07). |
| **Vật tư, dữ liệu có trước** | Đầu đọc QD2500 cắm vào điện thoại qua hub USB-C; **tờ mã cài đặt đã in** từ nhóm Lean. |
| **Công cụ** | Tờ mã cài đặt; một tem thùng hoặc tem bao thật để thử. |
| **An toàn** | Đừng quét mã cài đặt lạ ngoài tờ này: một mã sai đổi cả cách đầu đọc "gõ" và làm mọi ca sau đọc sai. Đã lỡ tay thì hỏi nhóm Lean, đừng đoán. |
| **Thiết bị đào tạo** | Bảng dưới đây |
| **Chủ tài liệu · Rev · Ngày · Trang** | Ban Lean Nền tảng · Rev 1 · 2026-12-11 · 11.1 |

**Cấu hình đã chọn (đang chạy được): Trigger + Multiple Labels per Frame + tắt Code 128.**

| Cài đặt | Mã vạch lệnh | Trang PRG / PDF | Ghi chú |
| --- | --- | --- | --- |
| Scan Mode = Trigger Single | `$CSNRM00` (mặc định xuất xưởng) | 82 / 94 | Bóp cò mới đọc |
| Multiple Labels per Frame = Enable | `$CSNML01` | 103 / 115 | Một lần bóp cò đọc được cả hai mã DataMatrix của tem |
| Multiple Labels Ordering by Code Symbology | `$CSNMS` | 103 / 115 | Mã hàng (DataMatrix lớn) ra trước, mã bao (DataMatrix nhỏ) sau |
| Code 128 = Disable | `$CC8EN00` | 137 / 149 | Khi đó tem chỉ còn **đúng hai mã DataMatrix**, không còn mã gây nhiễu |
| Intercharacter Delay = No Delay | `$CR2IC00` (mặc định, kiểm tra lại) | 63 / 75 | Không trễ giữa các ký tự |
| USB Keyboard Speed = 1 ms | `$CKBSP01` (mặc định, kiểm tra lại) | 65 / 77 | Tốc độ "gõ" nhanh nhất |

| Các bước chính | Điểm then chốt | Vì sao | Minh hoạ |
| --- | --- | --- | --- |
| **1.** Cắm đầu đọc vào hub USB-C của điện thoại | [Dễ] Dùng đúng đầu đọc có dây QD2500, đừng thay bằng đầu đọc Bluetooth | Bluetooth là kiểu máy khác và không nhanh hơn | — |
| **2.** Quét lần lượt các mã trong bảng, theo thứ tự bảng | [Hỏng] Hai mã mặc định (`$CR2IC00`, `$CKBSP01`) vẫn phải **kiểm tra lại**, đừng bỏ qua vì "mặc định" | Máy từng bị người khác đổi thì "mặc định" không còn đúng | — |
| **3.** Quét **Code 128 = Disable** (`$CC8EN00`) | [Hỏng] Không bỏ bước này | Tem còn mã Code 128 thì đầu đọc có thể đọc nhầm mã đó thay cho DataMatrix | — |
| **4.** Thử một tem thật trong **Sản lượng** | [An toàn] Tem phải xong sau **một** lần bóp cò (hoặc hai nếu tem cong, xem dưới) | Cấu hình chưa thử trên tem thật là cấu hình chưa biết có chạy | — |

### Thử đọc không cần bóp cò — CHƯA được chứng minh

> **Chưa chạy được.** Ngày 2026-12-11 máy vào **Stand Mode** (đèn xanh) nhưng **không đọc**
> khi đưa tem tới. Cho tới khi có người **tận mắt thấy một tem xong mà không bóp cò**, hãy
> dùng cấu hình bóp cò ở trên. Đừng nói với ai rằng đọc rảnh tay đã dùng được.

Các mã dùng để thử:

| Cài đặt | Mã vạch lệnh | Trang PRG / PDF |
| --- | --- | --- |
| Stand Mode / Object Detection | `$CSNRM05` | 82 / 94 |
| Corded Stand Mode = Generic Stand | `$CSMVS01` | PRG, mục Corded Stand Mode |
| Corded Stand Mode = Permanent Stand | `$CSMVS02` | PRG, mục Corded Stand Mode |
| Sensitivity = Low | `$CSMSE00` | PRG, mục Sensitivity |
| Sensitivity = High | `$CSMSE02` | PRG, mục Sensitivity |

Thử theo thang này, mỗi nấc một lần, dừng ngay khi tem xong không cần bóp cò:

1. **Sensitivity** từ Low sang High.
2. Chuyển sang **Generic Stand** (`$CSMVS01`).
3. Dùng **giá đỡ Datalogic chính hãng**: đặt đầu đọc vào giá, nó tự chuyển sang chế độ tự nhận (autosense) nhờ **từ tính** của giá (PRG trang 2).

Thử không ra thì **trở về cấu hình bóp cò** (`$CSNRM00`).

### Phương án khác (đã có tài liệu, chưa bật): Trigger Single + Pick Mode

Quét `$CSNRM00`, rồi `$CSNPM01` (Pick Mode, PRG trang 100 / PDF 112). Pick Mode **chỉ giải mã
mã nằm dưới chữ thập ngắm**. Hợp với bàn làm việc đông mã, hoặc mã bị cong vênh nặng; đổi lại
**mỗi tem tốn hai lần bóp cò**. **Pick Mode và Multiple Labels loại trừ nhau** — mỗi trạm chọn
**một** cách, không bật cả hai.

---

## Đọc màn hình và âm báo trong phiên quét

| Hạng mục | Nội dung |
| --- | --- |
| **Công việc** | Hiểu mỗi dòng chữ và tiếng báo trong phiên quét của màn hình **Sản lượng** khi **Đầu đọc** chọn **Máy quét**. Phiếu 11.2. |
| **Ai thao tác được** | `PRD_OUTPUT_CHANGE` (chương 07). |
| **Vật tư, dữ liệu có trước** | Đầu đọc đã cài theo phiếu 11.1; **Đầu đọc = Máy quét** đã chọn trên màn hình **Sản lượng**. |
| **Công cụ** | Phiên quét; loa hoặc tai nghe của điện thoại. |
| **An toàn** | Một mã **không thuộc tem** hoặc **đã đọc rồi** thì **không bao giờ được tính và không bao giờ được gửi**. Đó là chủ ý, không phải máy hỏng. |
| **Thiết bị đào tạo** | Bảng dưới đây |
| **Chủ tài liệu · Rev · Ngày · Trang** | Ban Lean Nền tảng · Rev 1 · 2026-12-11 · 11.2 |

| Dòng trên màn hình | Nghĩa là | Việc cần làm |
| --- | --- | --- |
| **Tem thùng: còn thiếu mã bao (DataMatrix nhỏ).** | Đang giữ một nửa tem thùng; còn thiếu mã bao | Bóp cò vào mã nhỏ |
| **Tem bao: còn thiếu mã hàng (DataMatrix lớn).** | Đang giữ một nửa tem bao; còn thiếu mã hàng | Bóp cò vào mã lớn |
| **Tem bao: còn thiếu mã hàng (DataMatrix lớn) và mã bao (DataMatrix nhỏ).** | Chưa giữ nửa nào | Bóp cò vào tem |
| **Mã này không thuộc tem — Tem bao: còn thiếu mã bao (DataMatrix nhỏ).** | Mã vừa đọc không phải một nửa của tem này (ví dụ mã của tem bên cạnh) | Đưa đầu đọc ra xa tem khác, đọc lại đúng mã còn thiếu |
| **Mã này đã đọc rồi — Tem bao: còn thiếu mã bao (DataMatrix nhỏ).** | Cùng một nửa vừa được đọc lần nữa | Chuyển sang mã còn thiếu, đừng đọc lại mã cũ |

| Các bước chính | Điểm then chốt | Vì sao | Minh hoạ |
| --- | --- | --- | --- |
| **1.** Bóp cò vào tem, đọc dòng **còn thiếu …** | [Hỏng] Dòng đó luôn nói **nửa nào còn thiếu**; làm theo nó, đừng đoán | Đọc lặp lại nửa đã có không làm tem xong | — |
| **2.** Nghe tiếng báo khi mã **không thuộc tem** | [Dễ] Tiếng này là **một tiếng ngắn riêng**, khác tiếng "đã giữ một nửa" và khác tiếng thấp trầm "bị từ chối" | Nghe là biết mà không phải nhìn màn hình | — |
| **3.** Gặp cùng một mã không thuộc tem liên tiếp | [Dễ] Lặp lại trong vòng **2 giây** thì **im lặng** (dòng chữ vẫn hiện cho đến khi đọc được một nửa tem hoặc mã khác) | Bóp cò giữ lâu trên mã lạ không làm điện thoại kêu liên tục | — |
| **4.** Tem bao cong (bao bóng, bao mềm): có thể chỉ đọc được **một** DataMatrix mỗi lượt | [Dễ] Ứng dụng **giữ nửa đó**; lượt bóp cò kế tiếp đọc nửa kia và tem xong | Không cần đọc cả hai trong cùng một lần | — |
| **5.** Chờ dấu tích / cập nhật bộ đếm rồi mới sang tem kế | [Hỏng] Cũng áp dụng 45 giây giữ mã như chương 07 | Mã giữ quá lâu sẽ bị bỏ để không ghép nhầm hai bao | — |

---

## Chậm: do đầu đọc hay do ứng dụng — phép thử hai dòng

| Hạng mục | Nội dung |
| --- | --- |
| **Công việc** | Tìm xem chậm là do đầu đọc hay do ứng dụng. Phiếu 11.3. |
| **Ai thao tác được** | Người đứng tại đầu đọc. |
| **Vật tư, dữ liệu có trước** | Cùng điện thoại, cùng đầu đọc, cùng một tem thật. |
| **Công cụ** | Một **ô nhập chữ trơn** trong trình duyệt (ví dụ ô tìm kiếm của trang web bất kỳ). |
| **An toàn** | Không có thao tác ghi ở phiếu này; ô nhập chỉ để thử, đừng thử trên ô của màn hình ghi sản lượng. |
| **Thiết bị đào tạo** | — |
| **Chủ tài liệu · Rev · Ngày · Trang** | Ban Lean Nền tảng · Rev 1 · 2026-12-11 · 11.3 |

| Các bước chính | Điểm then chốt | Vì sao | Minh hoạ |
| --- | --- | --- | --- |
| **1.** Trên **cùng điện thoại**, mở một ô nhập chữ trơn trong trình duyệt và chạm vào ô | [Hỏng] Phải cùng điện thoại và cùng đầu đọc | Đổi máy là đổi cả hai thứ cần so | — |
| **2.** Bóp cò đọc tem vào ô đó | [Dễ] Quan sát chữ hiện ra nhanh hay chậm | Ô trơn không có ứng dụng nào xen vào | — |
| **3.** Chậm cả ở ô trơn | [Hỏng] Lỗi nằm ở **đầu đọc**: kiểm tra lại các cài đặt ở phiếu 11.1 (đặc biệt Intercharacter Delay và USB Keyboard Speed) | Ứng dụng không liên quan khi ô trơn đã chậm | — |
| **4.** Nhanh ở ô trơn nhưng chậm trong ứng dụng | [An toàn] Lỗi nằm ở **ứng dụng**: báo cho nhóm Lean, kèm giờ và loại tem | Người vận hành không sửa được ứng dụng bằng cách đổi cài đặt đầu đọc | — |
