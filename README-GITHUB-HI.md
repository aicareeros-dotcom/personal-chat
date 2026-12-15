# VYBECHAT — GitHub upload aur Supabase setup

## Files
- `index.html` — responsive messaging dashboard
- `login.html`, `signup.html`, `verify.html` — separate authentication pages
- `style.css` — dark purple + neon cyan responsive styling
- `auth.js` — signup, OTP verify/resend, username login
- `app.js` — people search, direct chats, realtime messages, profile photo, media sharing, call UI
- `supabase-config.js` — browser-safe Supabase URL + publishable key
- `02_vybechat_chat_setup.sql` — chat tables/policies/storage/realtime setup
- `supabase/functions/username-login/index.ts` — username-to-email login function
- `supabase/config.toml` — Edge Function JWT setting

## GitHub upload
1. GitHub par apna VYBECHAT repository kholiye.
2. **Add file → Upload files** dabaiye.
3. Is ZIP ko extract karke is folder ke andar ke files upload kijiye. `supabase` folder ko bhi usi structure mein upload karna hai.
4. Commit changes kijiye.
5. GitHub Pages settings mein source branch/folder select kijiye (usually `main` / root).

## Supabase database
1. Supabase Dashboard → SQL Editor → New query.
2. `02_vybechat_chat_setup.sql` ka poora content paste karke Run kijiye.
3. Agar SQL error aaye to error text share karein; existing schema ke differences ke hisaab se adjust karna hoga.

## Username login Edge Function
1. Supabase CLI se project link karke deploy karein:
   `supabase link --project-ref tltoddudxlwopcwunutk`
2. Function deploy karein:
   `supabase functions deploy username-login --no-verify-jwt`
3. Function environment mein `SUPABASE_URL`, `SUPABASE_ANON_KEY`, aur `SUPABASE_SERVICE_ROLE_KEY` available honi chahiye. Service role key sirf Supabase function secret mein rakhein — GitHub ya browser JS mein kabhi nahi.

## Important notes
- `supabase-config.js` mein publishable/anon key browser ke liye hai; service_role key nahi.
- Email OTP ka expiry/template setup Supabase Auth settings se control hota hai.
- Audio/video calling WebRTC + STUN ke saath basic network par chalegi. Kuch networks par reliable calls ke liye TURN provider credentials add karne honge; TURN secret frontend mein mat rakhein.
- GitHub Pages static hosting hai. Database, auth, storage, realtime aur Edge Function Supabase par chalte hain.
