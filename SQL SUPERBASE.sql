-- ============================================================================
-- 1. BẢNG HỒ SƠ CHỦ QUÁN & TRẠNG THÁI GÓI (DÙNG THỬ 3 NGÀY / PRO 100K)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.cafe_profiles (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email TEXT NOT NULL,
  shop_name TEXT NOT NULL DEFAULT 'Quán Cafe của tôi',
  plan_status TEXT NOT NULL DEFAULT 'trial' CHECK (plan_status IN ('trial', 'pro')),
  expires_at TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '3 days'),
  sepay_code TEXT UNIQUE NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 2. BẢNG MENU MÓN (RIÊNG BIỆT TỪNG CHỦ QUÁN)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.cafe_products (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name TEXT NOT NULL,
  price INTEGER NOT NULL CHECK (price >= 0),
  category TEXT NOT NULL DEFAULT 'Cà Phê',
  icon TEXT DEFAULT '☕',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- ============================================================================
-- 3. BẢNG ĐƠN HÀNG & SỔ NỢ (HỖ TRỢ ĐỒNG BỘ OFFLINE QUA client_id)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.cafe_orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  client_id TEXT UNIQUE,
  user_id UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  table_name TEXT NOT NULL DEFAULT 'Mang đi',
  items JSONB NOT NULL DEFAULT '[]'::jsonb,
  total INTEGER NOT NULL DEFAULT 0,
  status TEXT NOT NULL DEFAULT 'paid' CHECK (status IN ('paid', 'debt')),
  customer_name TEXT,
  note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  paid_at TIMESTAMPTZ
);

-- Đảm bảo cột client_id tồn tại nếu bảng đã tạo từ phiên bản cũ
ALTER TABLE public.cafe_orders ADD COLUMN IF NOT EXISTS client_id TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS idx_cafe_orders_client_id ON public.cafe_orders(client_id);

-- ============================================================================
-- 4. BẢNG LƯU LỊCH SỬ GIAO DỊCH SEPAY (WEBHOOK ĐỐI SOÁT)
-- ============================================================================
CREATE TABLE IF NOT EXISTS public.cafe_sepay_payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  sepay_tx_id TEXT UNIQUE NOT NULL,
  user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  sepay_code TEXT,
  amount INTEGER NOT NULL,
  content TEXT,
  gateway TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Index tăng tốc truy vấn
CREATE INDEX IF NOT EXISTS idx_cafe_products_user ON public.cafe_products(user_id);
CREATE INDEX IF NOT EXISTS idx_cafe_orders_user_created ON public.cafe_orders(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_cafe_profiles_sepay ON public.cafe_profiles(sepay_code);

-- ============================================================================
-- 5. BẬT ROW LEVEL SECURITY (RLS) - AI CHỈ THẤY DATA CỦA QUÁN ĐÓ
-- ============================================================================
ALTER TABLE public.cafe_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cafe_products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cafe_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cafe_sepay_payments ENABLE ROW LEVEL SECURITY;

-- Policy cho cafe_profiles
DROP POLICY IF EXISTS "cafe_profiles_own_select" ON public.cafe_profiles;
CREATE POLICY "cafe_profiles_own_select" ON public.cafe_profiles
  FOR SELECT USING (auth.uid() = id);

DROP POLICY IF EXISTS "cafe_profiles_own_insert" ON public.cafe_profiles;
CREATE POLICY "cafe_profiles_own_insert" ON public.cafe_profiles
  FOR INSERT WITH CHECK (
    auth.uid() = id
    AND plan_status = 'trial'
    AND expires_at <= (NOW() + INTERVAL '3 days' + INTERVAL '5 minutes')
  );

DROP POLICY IF EXISTS "cafe_profiles_own_update" ON public.cafe_profiles;
CREATE POLICY "cafe_profiles_own_update" ON public.cafe_profiles
  FOR UPDATE USING (auth.uid() = id) WITH CHECK (auth.uid() = id);

-- Chặn user tự sửa plan_status / expires_at / sepay_code từ trình duyệt
CREATE OR REPLACE FUNCTION public.cafe_protect_profile_billing()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF auth.role() = 'authenticated' THEN
    NEW.plan_status := OLD.plan_status;
    NEW.expires_at := OLD.expires_at;
    NEW.sepay_code := OLD.sepay_code;
    NEW.email := OLD.email;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_cafe_protect_profile_billing ON public.cafe_profiles;
CREATE TRIGGER trg_cafe_protect_profile_billing
  BEFORE UPDATE ON public.cafe_profiles
  FOR EACH ROW
  EXECUTE FUNCTION public.cafe_protect_profile_billing();

-- Tự động tạo hồ sơ khi có user đăng ký mới (kể cả khi bật xác nhận Email)
CREATE OR REPLACE FUNCTION public.cafe_handle_new_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.cafe_profiles (id, email, shop_name, sepay_code)
  VALUES (
    NEW.id,
    COALESCE(NEW.email, ''),
    COALESCE(NULLIF(TRIM(NEW.raw_user_meta_data->>'shop_name'), ''), 'Quán Cafe của tôi'),
    'CF' || UPPER(SUBSTRING(REPLACE(NEW.id::text, '-', '') FROM 1 FOR 6))
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_cafe_on_auth_user_created ON auth.users;
CREATE TRIGGER trg_cafe_on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.cafe_handle_new_user();

-- Policy cho cafe_products
DROP POLICY IF EXISTS "cafe_products_own_all" ON public.cafe_products;
CREATE POLICY "cafe_products_own_all" ON public.cafe_products
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- Policy cho cafe_orders
DROP POLICY IF EXISTS "cafe_orders_own_all" ON public.cafe_orders;
CREATE POLICY "cafe_orders_own_all" ON public.cafe_orders
  FOR ALL USING (auth.uid() = user_id) WITH CHECK (auth.uid() = user_id);

-- Policy cho cafe_sepay_payments (user chỉ xem giao dịch của mình; webhook dùng service_role để ghi)
DROP POLICY IF EXISTS "cafe_sepay_payments_own_select" ON public.cafe_sepay_payments;
CREATE POLICY "cafe_sepay_payments_own_select" ON public.cafe_sepay_payments
  FOR SELECT USING (auth.uid() = user_id);

-- ============================================================================
-- 6. HÀM RPC TỰ ĐỘNG CỘNG 30 NGÀY KHI SEPAY WEBHOOK BẮN VỀ (CHỈ SERVICE_ROLE)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.cafe_apply_sepay_payment(
  p_sepay_tx_id TEXT,
  p_amount INTEGER,
  p_content TEXT,
  p_gateway TEXT DEFAULT 'SePay'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_profile RECORD;
  v_new_expiry TIMESTAMPTZ;
BEGIN
  IF p_sepay_tx_id IS NULL OR TRIM(p_sepay_tx_id) = '' THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'missing_tx_id');
  END IF;

  -- Chống xử lý trùng giao dịch
  IF EXISTS (SELECT 1 FROM public.cafe_sepay_payments WHERE sepay_tx_id = p_sepay_tx_id) THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'duplicate_tx');
  END IF;

  -- Chỉ kích hoạt nếu chuyển đủ >= 100.000đ
  IF COALESCE(p_amount, 0) < 100000 THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'insufficient_amount');
  END IF;

  -- Tìm chủ quán có sepay_code nằm trong nội dung chuyển khoản
  SELECT * INTO v_profile
  FROM public.cafe_profiles
  WHERE UPPER(COALESCE(p_content, '')) LIKE '%' || UPPER(sepay_code) || '%'
  LIMIT 1;

  IF NOT FOUND THEN
    INSERT INTO public.cafe_sepay_payments (sepay_tx_id, amount, content, gateway)
    VALUES (p_sepay_tx_id, p_amount, p_content, p_gateway);
    RETURN jsonb_build_object('ok', false, 'reason', 'user_not_found');
  END IF;

  -- Cộng thêm 30 ngày (nếu còn hạn thì cộng nối tiếp, hết hạn thì tính từ hôm nay)
  v_new_expiry := GREATEST(NOW(), COALESCE(v_profile.expires_at, NOW())) + INTERVAL '30 days';

  UPDATE public.cafe_profiles
  SET plan_status = 'pro',
      expires_at = v_new_expiry
  WHERE id = v_profile.id;

  INSERT INTO public.cafe_sepay_payments (sepay_tx_id, user_id, sepay_code, amount, content, gateway)
  VALUES (p_sepay_tx_id, v_profile.id, v_profile.sepay_code, p_amount, p_content, p_gateway);

  RETURN jsonb_build_object(
    'ok', true,
    'user_id', v_profile.id,
    'sepay_code', v_profile.sepay_code,
    'new_expires_at', v_new_expiry
  );
END;
$$;

-- Khóa quyền gọi trực tiếp từ trình duyệt (chỉ Webhook dùng service_role mới được gọi)
REVOKE ALL ON FUNCTION public.cafe_apply_sepay_payment(TEXT, INTEGER, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.cafe_apply_sepay_payment(TEXT, INTEGER, TEXT, TEXT) TO service_role;

-- ============================================================================
-- 7. BẬT REALTIME CHO cafe_profiles ĐỂ WEB TỰ ĐỘNG MỞ KHÓA NGAY KHI NHẬN TIỀN
-- ============================================================================
DO $$
BEGIN
  ALTER PUBLICATION supabase_realtime ADD TABLE public.cafe_profiles;
EXCEPTION
  WHEN duplicate_object THEN NULL;
END $$;
