# منصة واتساب أوف وايت
- `index.html`: الواجهة (GitHub Pages).
- `1-database.sql` ثم `2-timer.sql`: قسم `offwhite` داخل مشروع Supabase، مع المؤقت.
- `functions/ow-admin.ts` و`functions/ow-webhook.ts`: دوال الخادم، وVerify JWT مطفأ لهما لأن التحقق داخل الكود.
- أسرار أوف وايت في Supabase: `OW_TOKEN` و`OW_APP_SECRET` و`OW_VERIFY_TOKEN`. لا توضع هنا أبدًا، ولا ترفع ملفات العملاء إلى هذا المستودع.
