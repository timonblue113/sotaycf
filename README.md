# Sổ Tay Cafe — POS Offline-First + Tự Động Kích Hoạt SePay

Ứng dụng quản lý bán hàng quán cafe 1 chạm, hỗ trợ **mất mạng vẫn bán bình thường** (tự động đồng bộ khi có mạng), quản lý **sổ nợ**, **báo cáo doanh thu / xuất CSV / copy Zalo**, và **thu tiền gói Pro 100.000đ/tháng tự động qua SePay**.

---

## 1. Cấu trúc dự án
- `index.html` — Giao diện POS + PWA Offline-First + tự động lắng nghe kích hoạt Pro.
- `manifest.json` & `sw.js` — Hỗ trợ cài lên màn hình chính điện thoại/máy tính bảng và chạy offline.
- `SQL SUPERBASE.sql` — Schema Supabase, RLS bảo mật, trigger tạo profile & hàm RPC `cafe_apply_sepay_payment`.
- `supabase/functions/sepay-webhook/index.ts` — Edge Function nhận Webhook từ SePay để tự động mở khóa 30 ngày.

---

## 2. Hướng dẫn thiết lập Supabase & SePay (Kích hoạt tự động)

### Bước 1: Chạy SQL trên Supabase
1. Mở **Supabase Dashboard** → **SQL Editor**.
2. Dán toàn bộ nội dung file `SQL SUPERBASE.sql` và bấm **Run**.
3. Kiểm tra **Database → Replication** (hoặc Publications `supabase_realtime`) đã bật cho bảng `cafe_profiles`.

### Bước 2: Deploy Webhook nhận tiền SePay
1. Cài Supabase CLI hoặc dùng `npx supabase`:
   ```bash
   npx supabase login
   npx supabase link --project-ref <PROJECT_REF_CUA_BAN>
   npx supabase secrets set SEPAY_API_KEY=<CHUOI_API_KEY_BI_MAT_CUA_BAN>
   npx supabase functions deploy sepay-webhook --no-verify-jwt
   ```
   *(Lưu ý: Phải có `--no-verify-jwt` vì SePay gọi webhook bằng `Authorization: Apikey <SEPAY_API_KEY>`, không dùng JWT của Supabase).*
2. URL Webhook sau khi deploy sẽ có dạng:
   ```
   https://<PROJECT_REF_CUA_BAN>.supabase.co/functions/v1/sepay-webhook
   ```

### Bước 3: Cấu hình trên SePay.vn
1. Đăng nhập [SePay.vn](https://sepay.vn) → kết nối tài khoản ngân hàng (`BANK_CONFIG` trong `index.html`).
2. Vào mục **WebHooks** → **Thêm WebHook**:
   - **URL Webhook**: Dán URL `https://<PROJECT_REF>.supabase.co/functions/v1/sepay-webhook`
   - **Loại sự kiện**: Tiền vào (`in`)
   - **Kiểu chứng thực**: `API Key`
   - **API Key**: Nhập đúng `<CHUOI_API_KEY_BI_MAT_CUA_BAN>` đã set ở Bước 2.
3. Khi khách chuyển khoản **>= 100.000đ** kèm nội dung chứa mã `CF...`, SePay bắn webhook → Edge Function gọi `cafe_apply_sepay_payment` → cộng **30 ngày Pro** → màn hình khách hàng **tự động mở khóa ngay lập tức**.

---

## 3. Đưa lên GitHub Public & Chạy miễn phí trên GitHub Pages
1. Khởi tạo Git và đẩy lên GitHub:
   ```bash
   git init
   git add .
   git commit -m "Initial release: So Tay Cafe POS + SePay auto activation"
   git branch -M main
   git remote add origin https://github.com/<TEN_GITHUB>/<TEN_REPO>.git
   git push -u origin main
   ```
2. Vào **GitHub Repo → Settings → Pages**:
   - **Source**: `Deploy from a branch`
   - **Branch**: `main` / `/ (root)` → **Save**.
3. Sau 1–2 phút, app của bạn sẽ chạy public tại `https://<TEN_GITHUB>.github.io/<TEN_REPO>/`.
