(() => {
  const config = window.VYBECHAT_CONFIG;
  if (!window.supabase || !config?.supabaseUrl || !config?.supabaseAnonKey) {
    console.error("VYBECHAT Supabase configuration is missing.");
    return;
  }
  const client = window.supabase.createClient(config.supabaseUrl, config.supabaseAnonKey);
  window.vybechatSupabase = client;

  const byId = (id) => document.getElementById(id);
  const showMessage = (message, type = "") => {
    const el = byId("form-message") || byId("dashboard-message");
    if (el) { el.textContent = message; el.className = `form-message ${type}`.trim(); }
  };
  const busy = (id, value, text) => {
    const el = byId(id);
    if (!el) return;
    el.disabled = value;
    if (text) el.textContent = text;
  };

  // Registration: Supabase sends a signup OTP when email confirmation is enabled
  // and the project's email template is configured to display {{ .Token }}.
  byId("signup-form")?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const fullName = byId("full-name").value.trim();
    const username = byId("username").value.trim().replace(/^@/, "").toLowerCase();
    const email = byId("email").value.trim().toLowerCase();
    const password = byId("password").value;
    const confirmPassword = byId("confirm-password").value;

    if (!/^[a-z0-9_]{3,20}$/.test(username)) return showMessage("Username must be 3–20 characters: letters, numbers or underscore.", "error");
    if (password.length < 8) return showMessage("Password must be at least 8 characters.", "error");
    if (password !== confirmPassword) return showMessage("Passwords do not match.", "error");

    busy("signup-button", true, "Creating account…");
    showMessage("Creating your account…");
    try {
      const { data, error } = await client.auth.signUp({
        email, password,
        options: { data: { display_name: fullName, username } }
      });
      if (error) throw error;
      if (data.session) {
        // If email confirmation is disabled, do not pretend OTP verification occurred.
        showMessage("Account created and signed in. Opening VYBECHAT…", "success");
        window.location.href = "index.html";
        return;
      }
      sessionStorage.setItem("vybechat_pending_email", email);
      window.location.href = "verify.html";
    } catch (error) {
      showMessage(error.message || "Could not create account.", "error");
    } finally {
      busy("signup-button", false, "Create my account");
    }
  });

  // OTP verification.
  const pendingEmail = sessionStorage.getItem("vybechat_pending_email") || "";
  if (byId("verify-email") && pendingEmail) byId("verify-email").value = pendingEmail;

  byId("verify-form")?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const email = byId("verify-email").value.trim().toLowerCase();
    const token = byId("otp").value.trim();
    busy("verify-button", true, "Verifying…");
    try {
      const { error } = await client.auth.verifyOtp({ email, token, type: "signup" });
      if (error) throw error;
      sessionStorage.removeItem("vybechat_pending_email");
      showMessage("Email verified! Welcome to VYBECHAT.", "success");
      window.location.href = "index.html";
    } catch (error) {
      showMessage(error.message || "Verification failed. Check the code and try again.", "error");
    } finally {
      busy("verify-button", false, "Verify email");
    }
  });

  byId("resend-button")?.addEventListener("click", async () => {
    const email = byId("verify-email").value.trim().toLowerCase();
    if (!email) return showMessage("Enter your email address first.", "error");
    busy("resend-button", true, "Sending…");
    try {
      const { error } = await client.auth.resend({ type: "signup", email });
      if (error) throw error;
      showMessage("A new verification code has been requested. Check your inbox and spam folder.", "success");
    } catch (error) {
      showMessage(error.message || "Could not resend the code.", "error");
    } finally {
      busy("resend-button", false, "Resend code");
    }
  });

  // Username login is intentionally delegated to an Edge Function. The function
  // will map username -> email privately and authenticate without disclosing email.
  byId("login-form")?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const username = byId("login-username").value.trim().replace(/^@/, "").toLowerCase();
    const password = byId("login-password").value;
    if (!/^[a-z0-9_]{3,20}$/.test(username)) return showMessage("Enter a valid @username.", "error");
    busy("login-button", true, "Logging in…");
    try {
      const { data, error } = await client.functions.invoke("username-login", {
        body: { username, password }
      });
      if (error) throw error;
      if (!data?.access_token || !data?.refresh_token) {
        throw new Error("Username login service is not configured yet. We will set it up in the next backend step.");
      }
      const { error: sessionError } = await client.auth.setSession({
        access_token: data.access_token,
        refresh_token: data.refresh_token
      });
      if (sessionError) throw sessionError;
      showMessage("Login successful. Welcome back!", "success");
      window.location.href = "index.html";
    } catch (error) {
      showMessage(error.message || "Login failed. Check your username and password.", "error");
    } finally {
      busy("login-button", false, "Log in to VYBECHAT");
    }
  });

  // Protect the dashboard and provide logout.
  if (byId("signed-in-user")) {
    client.auth.getUser().then(({ data, error }) => {
      if (error || !data.user) {
        window.location.replace("login.html");
        return;
      }
      const label = data.user.user_metadata?.display_name || data.user.email || "VYBECHAT member";
      byId("signed-in-user").textContent = label;
    });
  }
  byId("logout-button")?.addEventListener("click", async () => {
    const { error } = await client.auth.signOut();
    if (error) return showMessage(error.message, "error");
    window.location.href = "login.html";
  });
})();
