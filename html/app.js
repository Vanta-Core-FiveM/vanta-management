// vanta-management page: the boss menu (employees, hiring, the business balance, stash, outfits) and the
// job-offer card. Every action goes to the server through the client; the server checks it and answers.
(() => {
    const IN_GAME = typeof window.GetParentResourceName === 'function';
    const $ = (s) => document.querySelector(s);
    const esc = (t) => String(t ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c]));
    const money = (n) => (n < 0 ? '−$' : '$') + Math.abs(Math.round(n || 0)).toLocaleString('en-US');

    const ICONS = {
        briefcase: '<rect x="3" y="7" width="18" height="13" rx="2"/><path d="M9 7V5a2 2 0 0 1 2-2h2a2 2 0 0 1 2 2v2"/><path d="M3 13h18"/>',
        users: '<circle cx="9" cy="8" r="3.5"/><path d="M2.5 20a6.5 6.5 0 0 1 13 0"/><path d="M16 4.5a3.5 3.5 0 0 1 0 7"/><path d="M18 14a6 6 0 0 1 3.5 6"/>',
        hand: '<path d="M18 11V6a2 2 0 0 0-4 0v5"/><path d="M14 10V4a2 2 0 0 0-4 0v6"/><path d="M10 10.5V6a2 2 0 0 0-4 0v8l-1.5-1.5a2 2 0 0 0-3 2.5L6 20a6 6 0 0 0 5 2h2a7 7 0 0 0 7-7v-4a2 2 0 0 0-4 0"/>',
        bank: '<path d="M3 21h18"/><path d="M4 10h16"/><path d="m12 3 9 7H3Z"/><path d="M6 10v8M10 10v8M14 10v8M18 10v8"/>',
        box: '<path d="M21 8 12 3 3 8v8l9 5 9-5Z"/><path d="m3 8 9 5 9-5"/><path d="M12 13v8"/>',
        shirt: '<path d="m4 7 4-3 1.5 2h5L16 4l4 3-2 4-2-1v11H8V10l-2 1Z"/>',
        dot: '<circle cx="12" cy="12" r="3"/>',
        info: '<circle cx="12" cy="12" r="10"/><path d="M12 16v-4"/><path d="M12 8h.01"/>',
    };
    const icon = (n) => `<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">${ICONS[n] || ''}</svg>`;

    const post = (event, data) =>
        IN_GAME
            ? fetch(`https://${GetParentResourceName()}/${event}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data || {}) })
                .then((r) => r.json())
                .catch(() => ({ error: 'error', message: 'Something went wrong' }))
            : Promise.resolve(window.MgPreview(event, data || {}));

    let toastTimer;
    function toast(text, ok) {
        if (!text) return;
        const el = $('#toast');
        el.textContent = text;
        el.className = `mg-toast ${ok ? 'ok' : 'err'}`;
        clearTimeout(toastTimer);
        toastTimer = setTimeout(() => el.classList.add('is-hidden'), 3200);
    }

    // ══ boss menu ═════════════════════════════════════════════════════════
    const st = { data: null, text: {}, items: [], view: 'employees', nearby: null, confirm: null, busy: false };
    const T = (k, fallback) => st.text[k] || fallback || '';

    async function act(action, data) {
        if (st.busy) return null;
        st.busy = true;
        const res = await post('action', { action, data });
        st.busy = false;
        if (!res || res.error) { toast((res && res.message) || 'Something went wrong', false); return null; }
        if (res.message) toast(res.message, true);
        if (res.overview && !res.overview.error) st.data = res.overview;
        return res;
    }

    function side() {
        const d = st.data || {};
        $('#brandIcon').innerHTML = icon(d.kind === 'gang' ? 'users' : 'briefcase');
        $('#label').textContent = d.label || '';
        $('#who').textContent = [d.boss, d.gradeName].filter(Boolean).join(' · ');
        const hasBalance = typeof d.balance === 'number';
        $('#balanceBox').classList.toggle('is-hidden', !hasBalance);
        $('#balanceLabel').textContent = T('money', 'Balance');
        if (hasBalance) $('#balance').textContent = money(d.balance);
        $('#closeBtn').textContent = T('exit', 'Close');

        const nav = [
            ['employees', T('manage', 'Employees'), 'users'],
            ['hire', T('hire', 'Hire'), 'hand'],
            ['money', T('money', 'Money'), 'bank'],
        ].map(([id, label, ic]) => `<button type="button" data-view="${id}" class="${st.view === id ? 'is-active' : ''}">${icon(ic)}${esc(label)}</button>`);
        nav.push('<hr>');
        nav.push(`<button type="button" data-stash>${icon('box')}${esc(T('storage', 'Stash'))}</button>`);
        if (d.wardrobe) nav.push(`<button type="button" data-wardrobe>${icon('shirt')}${esc(T('outfits', 'Outfits'))}</button>`);
        for (const item of st.items) nav.push(`<button type="button" data-item="${esc(item.id)}" title="${esc(item.txt)}">${icon('dot')}${esc(item.header)}</button>`);
        $('#nav').innerHTML = nav.join('');
    }

    function gradeSelect(e) {
        const opts = (st.data.grades || []).map((g) => `<option value="${g.level}" ${g.level === e.grade ? 'selected' : ''}>${esc(g.name)}</option>`).join('');
        return `<select class="grade" data-grade-for="${esc(e.citizenid)}">${opts}</select>`;
    }

    function employeesView() {
        const list = (st.data.employees || []).map((e) => {
            const status = e.online ? T('online', 'Online') : T('offline', 'Offline');
            const right = e.canManage
                ? `${gradeSelect(e)}<button type="button" class="btn small" data-set="${esc(e.citizenid)}">${esc(T('set', 'Set'))}</button>
                   <button type="button" class="btn small danger" data-fire="${esc(e.citizenid)}">${esc(st.confirm === e.citizenid ? T('confirm_fire', 'Sure?') : T('fire', 'Fire'))}</button>`
                : `<span class="pill ${e.isboss ? 'accent' : ''}">${esc(e.gradeName)}</span>`;
            return `<div class="item"><i class="dot ${e.online ? 'on' : ''}"></i>
                <div><strong>${esc(e.name)}</strong><small>${esc(e.gradeName)} · ${esc(status)}</small></div>
                <div class="right">${right}</div></div>`;
        });
        return `<h1>${esc(T('manage', 'Employees'))}</h1><p class="sub">${esc(T('manageSub'))}</p>
            <div class="list">${list.join('') || `<div class="empty">${esc(T('nobody', 'Nobody here yet.'))}</div>`}</div>`;
    }

    function hireView() {
        const people = st.nearby || [];
        const list = people.map((p) => `<div class="item"><i class="dot on"></i>
            <div><strong>${esc(p.name)}</strong><small>ID ${esc(p.id)}</small></div>
            <div class="right"><button type="button" class="btn small primary" data-hire="${esc(p.id)}">${esc(T('hire_one', 'Offer'))}</button></div></div>`);
        return `<h1>${esc(T('hire', 'Hire'))}</h1><p class="sub">${esc(T('hireSub'))}</p>
            <div class="row-actions"><button type="button" class="btn small" data-refresh>${esc(T('refresh', 'Refresh'))}</button></div>
            <div class="list">${list.join('') || `<div class="empty">${esc(T('nobody_near', 'Nobody close enough.'))}</div>`}</div>`;
    }

    function moneyView() {
        const d = st.data;
        const box = typeof d.balance === 'number'
            ? `<div class="money"><small>${esc(d.label)}</small><strong>${money(d.balance)}</strong></div>
               <div class="note">${icon('info')}<span>${esc(T('bank_note'))}</span></div>`
            : `<div class="empty">${esc(T('no_bank', 'vanta-banking is not running.'))}</div>`;
        return `<h1>${esc(T('money', 'Money'))}</h1><p class="sub">${esc(T('moneySub'))}</p>${box}`;
    }

    function render() {
        if (!st.data) return;
        side();
        const views = { employees: employeesView, hire: hireView, money: moneyView };
        $('#main').innerHTML = (views[st.view] || employeesView)();
    }

    async function loadNearby() {
        const res = await act('Nearby');
        st.nearby = (res && res.players) || [];
        render();
    }

    $('#menu').addEventListener('click', async (e) => {
        const t = e.target.closest('button');
        if (!t) return;
        if (t.dataset.close !== undefined) return post('close');
        if (t.dataset.view) {
            st.view = t.dataset.view;
            st.confirm = null;
            render();
            if (st.view === 'hire') loadNearby();
            return;
        }
        if (t.dataset.stash !== undefined) return act('Stash');
        if (t.dataset.wardrobe !== undefined) return post('wardrobe');
        if (t.dataset.item) return post('item', { id: t.dataset.item });
        if (t.dataset.refresh !== undefined) return loadNearby();
        if (t.dataset.set) {
            const sel = document.querySelector(`select[data-grade-for="${CSS.escape(t.dataset.set)}"]`);
            if (sel) { await act('SetGrade', { citizenid: t.dataset.set, grade: Number(sel.value) }); render(); }
            return;
        }
        if (t.dataset.fire) {
            if (st.confirm !== t.dataset.fire) { st.confirm = t.dataset.fire; return render(); }
            st.confirm = null;
            await act('Fire', { citizenid: t.dataset.fire });
            return render();
        }
        if (t.dataset.hire) {
            const res = await act('Hire', { id: Number(t.dataset.hire) });
            if (res) loadNearby();
        }
    });

    // ══ offer card ════════════════════════════════════════════════════════
    let offerTimer;
    function showOffer(d) {
        clearInterval(offerTimer);
        const el = $('#offer');
        if (!d.show) return el.classList.add('is-hidden');
        $('#offerIcon').innerHTML = icon('briefcase');
        $('#offerText').textContent = d.text || '';
        $('#offerKeys').textContent = d.keys || '';
        let left = Number(d.seconds) || 30;
        $('#offerTime').textContent = left;
        el.classList.remove('is-hidden');
        offerTimer = setInterval(() => {
            left -= 1;
            $('#offerTime').textContent = Math.max(0, left);
            if (left <= 0) { clearInterval(offerTimer); el.classList.add('is-hidden'); }
        }, 1000);
    }

    // ══ messages from the client ══════════════════════════════════════════
    window.addEventListener('message', (e) => {
        const d = e.data || {};
        if (d.action === 'open') {
            st.data = d.data;
            st.text = d.text || {};
            st.items = Array.isArray(d.items) ? d.items : [];
            st.view = 'employees';
            st.nearby = null;
            st.confirm = null;
            $('#menu').classList.remove('is-hidden');
            render();
        } else if (d.action === 'close') {
            $('#menu').classList.add('is-hidden');
        } else if (d.action === 'offer') {
            showOffer(d);
        }
    });
    window.addEventListener('keydown', (e) => {
        if (e.key === 'Escape' && !$('#menu').classList.contains('is-hidden')) post('close');
    });

    if (IN_GAME) {
        post('vantaAccent').then((d) => { if (d && /^#[0-9a-f]{3,8}$/i.test(d.accent || '')) document.documentElement.style.setProperty('--v-accent', d.accent); });
    }

    // ══ browser preview: sample data (?offer shows the offer card) ═════════
    if (!IN_GAME) {
        document.body.style.background = 'linear-gradient(180deg, #374151, #111827)';
        const grades = [
            { level: 0, name: 'Recruit' }, { level: 1, name: 'Officer' }, { level: 2, name: 'Sergeant' },
            { level: 3, name: 'Lieutenant' }, { level: 4, name: 'Chief', isboss: true },
        ];
        const db = {
            kind: 'job', name: 'police', label: 'Law Enforcement', boss: 'Jordan Vale', grade: 4, gradeName: 'Chief',
            balance: 182400, wardrobe: true, grades,
            employees: [
                { citizenid: 'BOSS01', name: 'Jordan Vale', grade: 4, gradeName: 'Chief', isboss: true, online: true, canManage: false },
                { citizenid: 'ABC123', name: 'Sam Cruz', grade: 2, gradeName: 'Sergeant', online: true, canManage: true },
                { citizenid: 'DEF456', name: '<b>Alex</b> Reyes', grade: 0, gradeName: 'Recruit', online: false, canManage: true },
            ],
        };
        window.MgPreview = (event, data) => {
            if (event !== 'action') return {};
            const a = data.action;
            const p = data.data || {};
            if (a === 'Nearby') return { players: [{ id: 12, name: 'Riley Park' }, { id: 31, name: 'Casey Moon' }] };
            if (a === 'SetGrade') {
                const e = db.employees.find((x) => x.citizenid === p.citizenid);
                const g = grades.find((x) => x.level === p.grade);
                if (!e || !g) return { error: 'bad_grade', message: 'That grade does not exist.' };
                if (e.grade === g.level) return { error: 'same_grade', message: 'They already have that grade.' };
                e.grade = g.level; e.gradeName = g.name;
                return { ok: true, message: `${e.name} is now ${g.name}.`, overview: db };
            }
            if (a === 'Fire') {
                db.employees = db.employees.filter((x) => x.citizenid !== p.citizenid);
                return { ok: true, message: 'They have been let go.', overview: db };
            }
            if (a === 'Hire') return { ok: true, message: 'Offer sent.' };
            if (a === 'Stash') return { ok: true, close: true };
            return { ok: true };
        };
        if (location.search === '?offer') {
            window.postMessage({ action: 'offer', show: true, seconds: 30, text: 'Jordan Vale offers you a place in Law Enforcement', keys: 'Press Y to accept' }, '*');
        } else {
            window.postMessage({
                action: 'open', data: db, items: [{ id: 1, header: 'Vehicle shop', txt: 'Order company cars' }],
                text: { manage: 'Manage Employees', manageSub: 'Check your Employees List', hire: 'Hire Employees', hireSub: 'Hire Nearby Civilians',
                    money: 'Money Management', moneySub: 'Check your Company Balance', storage: 'Storage Access', outfits: 'Outfits', fire: 'Fire Employee', exit: 'Close',
                    bank_note: 'Deposits, withdrawals and who may use this account are handled at any bank branch, where you manage the account as the boss.' },
            }, '*');
        }
    }
})();
