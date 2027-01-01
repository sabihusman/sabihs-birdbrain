// Links already sent by email point at the old web app's pages (DECISIONS.md #247).
(() => {
  const hash = location.hash;
  if (hash.startsWith('#/reset-password')) {
    const token = new URLSearchParams(hash.split('?')[1] ?? '').get('token') ?? '';
    location.replace(`./reset.html#token=${encodeURIComponent(token)}`);
    return;
  }
  if (hash.startsWith('#/signup?invite=')) document.getElementById('invite').hidden = false;
  // Nothing else from the address is needed, and an invite's token should not stay in the history.
  if (hash) history.replaceState(null, '', location.pathname);
})();
