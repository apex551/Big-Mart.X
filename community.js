/* Big Mart.X community client. Requires config.js with a publishable/anon key only. */
(() => {
  const cfg = window.BMX_CONFIG || {};
  const url = String(cfg.SUPABASE_URL || '').replace(/\/+$/, '');
  const key = String(cfg.SUPABASE_ANON_KEY || '');
  const ready = !!(url && key && !key.includes('PASTE_') && window.supabase?.createClient);
  const $ = (s) => document.querySelector(s);
  const status = (message) => { const el = $('#bmSignupStatus'); if (el) el.textContent = message; };
  let client = null, session = null, channel = null, loginMode = false, generalChannelId = null;
  if (ready) client = window.supabase.createClient(url, key, { auth: { persistSession: true, autoRefreshToken: true, detectSessionInUrl: true } });

  function showAuth() {
    $('#bmAccountModal')?.classList.add('open');
    $('#bmDashboardModal')?.classList.remove('open');
    status(ready ? 'Use your email and password. Email confirmation may be required.' : 'Supabase URL is configured. Add the publishable/anon key in config.js to activate real accounts.');
  }
  function updateAuthMode() {
    const title = $('#bmAccountTitle'), submit = $('#bmxAuthSubmit'), toggle = $('#bmxLoginMode');
    if (title) title.textContent = loginMode ? 'Welcome back' : 'Create your account';
    if (submit) submit.textContent = loginMode ? 'Sign in securely' : 'Create secure account';
    if (toggle) toggle.textContent = loginMode ? 'Need an account? Sign up' : 'I already have an account · Sign in';
    document.querySelectorAll('#bmSignupForm [name="bmRole"], #bmSellerNote, #bmRights, #bmName').forEach(el => {
      el.closest('.bm-field')?.classList.toggle('bmx-hidden', loginMode);
      if (el.id === 'bmRights') el.closest('label')?.classList.toggle('bmx-hidden', loginMode);
      if (el.id === 'bmRights') el.required = !loginMode;
      if (el.id === 'bmName') el.required = !loginMode;
    });
  }
  $('#bmxLoginMode')?.addEventListener('click', () => { loginMode = !loginMode; updateAuthMode(); });
  // Capture before the old localStorage-only preview handler so a real account is never silently faked.
  document.addEventListener('click', (event) => {
    if (event.target.closest('#bmAccount')) { event.preventDefault(); event.stopImmediatePropagation(); showAuth(); }
  }, true);
  document.addEventListener('submit', async (event) => {
    if (event.target?.id !== 'bmSignupForm') return;
    event.preventDefault(); event.stopImmediatePropagation();
    const email = $('#bmEmail')?.value.trim().toLowerCase();
    const password = $('#bmPassword')?.value || '';
    const displayName = $('#bmName')?.value.trim() || 'Player';
    const requestedRole = document.querySelector('input[name="bmRole"]:checked')?.value || 'buyer';
    const sellerNote = $('#bmSellerNote')?.value.trim() || '';
    if (!ready) { status('Account service is not activated yet. Add the Supabase publishable/anon key to config.js.'); return; }
    if (!email || password.length < 8) { status('Enter a valid email and a password of at least 8 characters.'); return; }
    const submit = $('#bmxAuthSubmit'); if (submit) { submit.disabled = true; submit.textContent = 'Please wait…'; }
    try {
      const result = loginMode
        ? await client.auth.signInWithPassword({ email, password })
        : await client.auth.signUp({ email, password, options: { data: { display_name: displayName, requested_role: requestedRole, seller_description: sellerNote } } });
      if (result.error) throw result.error;
      if (!result.data.session) {
        status('Account created. Check your email to confirm it, then sign in.');
      } else {
        session = result.data.session;
        const metadata = session.user.user_metadata || {};
        if (metadata.requested_role === 'seller') {
          const existing = await client.from('bmx_seller_applications').select('id').eq('user_id',session.user.id).limit(1);
          if (!existing.data?.length) {
            const { error: sellerError } = await client.from('bmx_seller_applications').insert({ user_id: session.user.id, store_name: metadata.display_name || displayName, description: metadata.seller_description || sellerNote });
            if (sellerError) status('Account created, but seller application could not be saved: ' + sellerError.message);
          }
        }
        $('#bmAccountModal')?.classList.remove('open');
        await refreshPlayer();
      }
    } catch (error) { status(error.message || 'Could not complete sign-in.'); }
    finally { if (submit) { submit.disabled = false; submit.textContent = loginMode ? 'Sign in securely' : 'Create secure account'; } }
  }, true);

  async function refreshPlayer() {
    if (!ready) return;
    const auth = await client.auth.getSession(); session = auth.data.session;
    if (!session) { renderGuest(); return; }
    const [profileResult, quotaResult, ordersResult, subscriptionResult] = await Promise.all([
      client.from('bmx_public_profiles').select('gamer_tag,bio,theme_key,name_tag,chat_font').eq('user_id', session.user.id).maybeSingle(),
      client.rpc('bmx_get_download_quota'),
      client.from('bmx_orders').select('id,status,total_usd,created_at').eq('buyer_id',session.user.id).order('created_at',{ascending:false}).limit(5),
      client.from('bmx_subscriptions').select('plan_code,status,ends_at').eq('user_id',session.user.id).eq('status','active').order('ends_at',{ascending:false}).limit(1)
    ]);
    const profile = profileResult.data || {};
    const tier = quotaResult.data?.tier || 'player';
    const tag = profile.gamer_tag || session.user.user_metadata?.display_name || 'Player';
    const player = $('#bmxPlayerCard');
    const recentOrders = ordersResult.data || [];
    const activeSub = subscriptionResult.data?.[0];
    if (player) player.innerHTML = `<strong>${escapeHTML(tag)} ${profile.name_tag ? `<small>${escapeHTML(profile.name_tag)}</small>` : ''}</strong><span>${escapeHTML(tier.replace('_',' ').toUpperCase())} · ${escapeHTML(session.user.email || '')}</span><p>${activeSub ? `Active plan: ${escapeHTML(activeSub.plan_code)}` : 'No active paid membership'}</p><strong>Recent orders</strong>${recentOrders.length ? recentOrders.map(o=>`<span>Order ${escapeHTML(o.id.slice(0,8))} · ${escapeHTML(o.status)} · $${Number(o.total_usd).toFixed(2)}</span>`).join('') : '<span>No orders yet.</span>'}<button class="bm-tab" id="bmxEditProfile" type="button">Edit gamer profile</button><button class="bm-tab" id="bmxSignOut" type="button">Sign out</button>`;
    const quota = $('#bmxQuota');
    if (quota) quota.innerHTML = `<strong>${Number(quotaResult.data?.remaining ?? 2)} downloads left today</strong><span>${escapeHTML(tier.replace('_',' '))} · ${Number(quotaResult.data?.used ?? 0)} / ${Number(quotaResult.data?.daily_limit ?? 2)} used · resets at UTC midnight</span>`;
    $('#bmAccount').textContent = 'My account';
    $('#bmxEditProfile')?.addEventListener('click', editProfile);
    $('#bmxSignOut')?.addEventListener('click', async () => { await client.auth.signOut(); session = null; renderGuest(); $('#bmAccount').textContent = 'Account'; });
    await loadChat();
  }
  function renderGuest() {
    const p = $('#bmxPlayerCard'); if (p) p.innerHTML = '<strong>Guest Player</strong><span>Sign in to edit your profile and see your tier.</span><button class="bm-tab" id="bmxGuestSignIn" type="button">Sign in / Create account</button>';
    $('#bmxGuestSignIn')?.addEventListener('click', showAuth);
    const q = $('#bmxQuota'); if (q) q.innerHTML = '<strong>2 downloads per day</strong><span>Player tier · sign in to view your remaining quota.</span>';
    $('#bmxChatLog').innerHTML = '<p class="bmx-muted">Sign in to join the gamer lobby.</p>';
  }
  async function editProfile() {
    if (!session) return;
    const gamerTag = prompt('Your gamer tag (max 32 characters):', 'Player'); if (gamerTag === null) return;
    const bio = prompt('Short gamer bio (max 240 characters):', '') ?? '';
    const theme = prompt('Theme: classic, midnight, neon, royal. Paid membership required for non-classic themes.', 'classic') || 'classic';
    const nameTag = prompt('King name tag (leave blank for none):', '') || '';
    const font = prompt('Chat font: system, orbitron, oxanium, mono. Plus or higher required for custom fonts.', 'system') || 'system';
    const { error } = await client.rpc('bmx_update_player_style', { p_gamer_tag: gamerTag, p_bio: bio, p_theme: theme, p_name_tag: nameTag, p_chat_font: font });
    if (error) alert(error.message); else await refreshPlayer();
  }
  function escapeHTML(value) { return String(value ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c])); }

  // Search active listings in Supabase; the local cards remain a preview fallback until configured.
  $('#bmxGameSearch')?.addEventListener('submit', async (event) => {
    event.preventDefault();
    const query = $('#bmxSearchInput').value.trim();
    const message = $('#bmxSearchStatus');
    if (!ready) {
      const cards = [...document.querySelectorAll('#products .card')];
      let shown = 0;
      cards.forEach(card => { const match = !query || card.textContent.toLowerCase().includes(query.toLowerCase()); card.hidden = !match; if (match) shown++; });
      if (message) message.textContent = `${shown} sample catalogue item(s) match. Connect Supabase to search published listings.`;
      return;
    }
    if (message) message.textContent = 'Searching published games…';
    const { data, error } = await client.rpc('bmx_search_games', { p_query: query, p_limit: 30 });
    if (error) { if (message) message.textContent = error.message; return; }
    const cards = [...document.querySelectorAll('#products .card')]; cards.forEach(card => card.hidden = true);
    const grid = $('#products .grid'); let resultBox = $('#bmxSearchResults');
    if (!resultBox) { resultBox = document.createElement('div'); resultBox.id = 'bmxSearchResults'; resultBox.className = 'grid'; grid.after(resultBox); }
    resultBox.innerHTML = '';
    (data || []).forEach(item => {
      const card = document.createElement('article'); card.className = 'card';
      const body = document.createElement('div'); body.className = 'card-body';
      const tag = document.createElement('span'); tag.className = 'tag'; tag.textContent = `${item.game_title || 'Game'} · ${item.platform || 'Platform details on listing'}`;
      const title = document.createElement('h3'); title.textContent = item.title;
      const desc = document.createElement('p'); desc.textContent = item.description || '';
      const price = document.createElement('p'); price.className = 'small-note'; price.textContent = item.price_usd == null ? '' : `$${Number(item.price_usd).toFixed(2)}`;
      body.append(tag,title,desc,price); card.append(body); resultBox.append(card);
    });
    if (message) message.textContent = `${(data || []).length} published listing(s) found.`;
  });

  async function loadChat() {
    if (!ready || !session) return;
    const { data: channels, error: channelError } = await client.from('bmx_chat_channels').select('id,slug,title').eq('slug','general').limit(1);
    if (channelError || !channels?.length) { $('#bmxChatStatus').textContent = channelError?.message || 'General lobby is not configured.'; return; }
    generalChannelId = channels[0].id;
    const { data, error } = await client.from('bmx_chat_messages').select('id,user_id,body,font_key,name_effect,created_at').eq('channel_id',generalChannelId).eq('status','visible').order('created_at',{ascending:false}).limit(60);
    if (error) { $('#bmxChatStatus').textContent = error.message; return; }
    renderMessages((data || []).reverse());
    if (channel) client.removeChannel(channel);
    channel = client.channel('bmx-general-lobby').on('postgres_changes',{event:'INSERT',schema:'public',table:'bmx_chat_messages',filter:`channel_id=eq.${generalChannelId}`},payload => appendMessage(payload.new)).subscribe();
    $('#bmxChatStatus').textContent = 'Connected to General Lobby. Be respectful; report abusive messages to moderators.';
  }
  function appendMessage(row) {
    const log = $('#bmxChatLog'); if (!log || !row || row.status === 'removed') return;
    const item = document.createElement('div'); item.className = 'bmx-chat-item';
    const meta = document.createElement('small'); meta.textContent = `${row.user_id === session?.user?.id ? 'You' : 'Player'} · ${new Date(row.created_at).toLocaleTimeString()}`;
    const text = document.createElement('p'); text.textContent = row.body;
    if (row.font_key && row.font_key !== 'system') text.style.fontFamily = row.font_key === 'orbitron' ? 'Orbitron,sans-serif' : row.font_key === 'oxanium' ? 'Oxanium,sans-serif' : 'monospace';
    item.append(meta,text); log.append(item); log.scrollTop = log.scrollHeight;
  }
  function renderMessages(rows) { const log = $('#bmxChatLog'); if (!log) return; log.innerHTML = ''; rows.forEach(appendMessage); if (!rows.length) log.innerHTML = '<p class="bmx-muted">No messages yet. Start the conversation.</p>'; }
  $('#bmxChatForm')?.addEventListener('submit', async event => {
    event.preventDefault();
    if (!ready || !session) { $('#bmxChatStatus').textContent = 'Sign in first to send a message.'; showAuth(); return; }
    const input = $('#bmxChatInput'), body = input.value.trim(); if (!body) return;
    const { error } = await client.rpc('bmx_send_chat_message', { p_channel: generalChannelId, p_body: body, p_font: $('#bmxChatFont').value, p_name_effect: 'none' });
    if (error) $('#bmxChatStatus').textContent = error.message; else input.value = '';
  });

  if (ready) client.auth.onAuthStateChange((_event, nextSession) => { session = nextSession; if (session) setTimeout(refreshPlayer, 0); else renderGuest(); });
  if (ready) refreshPlayer().catch(() => renderGuest()); else renderGuest();
  updateAuthMode();
})();
