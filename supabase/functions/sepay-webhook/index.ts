// Supabase Edge Function: sepay-webhook
// Nhận webhook từ SePay (https://sepay.vn) và tự động gia hạn gói Pro 30 ngày.
//
// Biến môi trường cần cài trong Supabase Dashboard -> Edge Functions -> Secrets:
// - SEPAY_API_KEY: Chuỗi API Key bạn cấu hình trong Webhook của SePay (Authorization: Apikey <KEY>)
//   (SUPABASE_URL và SUPABASE_SERVICE_ROLE_KEY được Supabase tự động cung cấp)

import { createClient } from 'https://esm.sh/@supabase/supabase-js@2';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
  }

  if (req.method !== 'POST') {
    return new Response(JSON.stringify({ success: false, error: 'Method not allowed' }), {
      status: 405,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }

  try {
    // 1. Xác thực Webhook từ SePay (Header: Authorization: Apikey <SEPAY_API_KEY>)
    const expectedKey = Deno.env.get('SEPAY_API_KEY');
    if (expectedKey) {
      const authHeader = req.headers.get('authorization') || req.headers.get('Authorization') || '';
      const token = authHeader.replace(/^Apikey\s+/i, '').trim();
      if (!token || token !== expectedKey) {
        return new Response(JSON.stringify({ success: false, error: 'Unauthorized' }), {
          status: 401,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        });
      }
    }

    const payload = await req.json();

    // 2. Chỉ xử lý giao dịch tiền VÀO (transferType === 'in')
    if (payload.transferType && payload.transferType !== 'in') {
      return new Response(JSON.stringify({ success: true, ignored: 'not_incoming_transfer' }), {
        status: 200,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const sepayTxId = String(payload.id ?? payload.referenceCode ?? '');
    const amount = Number(payload.transferAmount ?? payload.amount ?? 0);
    const content = String(payload.content ?? payload.description ?? '');
    const gateway = String(payload.gateway ?? 'SePay');

    if (!sepayTxId || !Number.isFinite(amount)) {
      return new Response(JSON.stringify({ success: false, error: 'Invalid payload' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    // 3. Gọi hàm RPC bằng service_role để cộng 30 ngày cho chủ quán
    const supabaseUrl = Deno.env.get('SUPABASE_URL')!;
    const serviceRoleKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY')!;
    const supabaseAdmin = createClient(supabaseUrl, serviceRoleKey);

    const { data, error } = await supabaseAdmin.rpc('cafe_apply_sepay_payment', {
      p_sepay_tx_id: sepayTxId,
      p_amount: Math.round(amount),
      p_content: content,
      p_gateway: gateway,
    });

    if (error) {
      console.error('RPC error:', error);
      return new Response(JSON.stringify({ success: false, error: error.message }), {
        status: 500,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    return new Response(JSON.stringify({ success: true, result: data }), {
      status: 200,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  } catch (err) {
    console.error('Webhook error:', err);
    return new Response(JSON.stringify({ success: false, error: String(err) }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
});
