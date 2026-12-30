# منصة واتساب أوف وايت
- `index.html`: الواجهة (GitHub Pages).
- `1-database.sql` ثم `2-timer.sql`: قسم `offwhite` داخل مشروع Supabase، مع المؤقت.
- `functions/ow-admin.ts` و`functions/ow-webhook.ts`: دوال الخادم، وVerify JWT مطفأ لهما لأن التحقق داخل الكود.
- الأسرار المشتركة في Supabase: `WA_TOKEN` و`WA_APP_SECRET` و`WA_VERIFY_TOKEN`. لا توضع هنا أبدًا، ولا ترفع ملفات العملاء إلى هذا المستودع.
