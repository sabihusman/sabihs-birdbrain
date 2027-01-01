// The page an emailed password link opens (DECISIONS.md #78, #247). The token leaves the address bar at once.
(() => {
  const API = 'https://bird-brain.duckdns.org';
  const ASK_AGAIN = 'In the app, tap Sign in, then “Forgot password?” for a new one.';
  const token = new URLSearchParams(location.hash.slice(1)).get('token') ?? '';
  if (location.hash) history.replaceState(null, '', location.pathname);
  const byId = (id) => document.getElementById(id);
  const form = byId('form');
  const password = byId('password');
  const again = byId('again');
  const save = byId('save');
  const message = byId('message');
  if (!token) {
    message.textContent = `This link is incomplete. ${ASK_AGAIN}`;
    return;
  }
  form.hidden = false;
  const match = () => again.setCustomValidity(again.value && again.value !== password.value ? 'The two passwords are different.' : '');
  password.addEventListener('input', match);
  again.addEventListener('input', match);
  form.addEventListener('submit', async (e) => {
    e.preventDefault();
    if (save.disabled) return;
    save.disabled = true;
    message.textContent = '';
    try {
      const res = await fetch(`${API}/v1/auth/reset-password`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ token, newPassword: password.value }) });
      const error = res.ok ? null : ((await res.json().catch(() => ({}))).error ?? '');
      if (res.ok) {
        form.remove();
        message.textContent = 'Password changed. You’re signed out everywhere. Open Birdbrain on your iPhone and sign in with the new one.';
      } else if (error === 'invalid_token') {
        form.remove();
        message.textContent = `This link has expired or was already used. ${ASK_AGAIN}`;
      } else message.textContent = error === 'rate_limited' ? 'Too many tries. Wait a few minutes and try again.' : 'That didn’t work. Try again in a minute.';
    } catch {
      message.textContent = 'Could not reach the server. Check your connection and try again.';
    } finally {
      save.disabled = false;
    }
  });
})();
