PERSONAL CHAT — MULTI-USER STARTER

This version allows any person to register with their own email and a separate chat password, search for another registered user by exact email, and start a private one-to-one conversation.

FILES
- index.html: responsive WhatsApp-inspired chat UI
- schema.sql: profiles, conversations, participants, messages, private storage, RLS and RPC functions

SETUP
1. Create a Supabase project.
2. Open SQL Editor > New query.
3. Paste all of schema.sql and Run.
4. Authentication > Providers > Email: enable Email. For real use, keep email confirmation ON and configure SMTP if needed.
5. In Supabase Project Settings > API (or Connect), copy the Project URL and publishable key. Do not use a service_role/secret key.
6. Edit index.html and replace YOUR_SUPABASE_PROJECT_URL and YOUR_SUPABASE_PUBLISHABLE_KEY.
7. Create a public GitHub repository named personal-chat. Upload index.html to repository root.
8. Repository Settings > Pages > Deploy from a branch > main > /(root) > Save.
9. In Supabase Authentication > URL Configuration, add your GitHub Pages URL to Site URL / Redirect URLs.
10. Open the site. Each person chooses Create account with their own email, password and display name. Confirm email if confirmation is enabled. Then log in.
11. To start a chat, enter the other person's exact registered email in Search people.

IMPORTANT
- Users need real, accessible email addresses if email confirmation is enabled. A fake address cannot receive confirmation or password reset messages.
- The chat password is a separate password for this website. Never ask users for their Gmail password.
- This is a starter project, not an end-to-end encrypted messenger. Supabase stores messages and media. Do not use it for highly sensitive conversations.
- Search currently matches exact email only; it does not expose a public user directory.
- Mobile-first responsive layout: on phones the chat list and conversation open as separate full-screen views, with a back button.
- Supports text, photo/video, recorded voice messages, typing broadcast, online presence, read receipts, last-seen timestamp, and deleting your own messages for both users.
- This package does NOT yet include live voice/video calling; that requires WebRTC call signaling and TURN/STUN configuration, which is a separate implementation.
- Last-seen is best effort; if a browser is force-closed or the device loses power, it may not update immediately.
- Media files are limited to 45 MB. Signed media URLs expire after one hour.
- Before production, add rate limits, abuse reporting/blocking, account deletion, pagination, backup policy, and review SQL policies.
- GitHub Pages hosts static files publicly. The Supabase publishable key is expected to be visible in the browser; security depends on the SQL RLS policies. Never put a secret/service_role key in index.html.
