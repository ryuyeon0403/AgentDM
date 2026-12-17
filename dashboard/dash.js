// Jira 대시보드 (앱용, 시안 F 기반 · 평면 2D — three.js/WebGL 없음)
// 데이터는 앱(Swift)이 넣어 준다: window.dashLoad(json)
// json: {updatedAt, source:'jira'|'file', error, site, issues:[{key,title,status,statusName,prio,created,updated,reporter,desc,as,to,comments,attachments,url,deploy}]}
(function () {
  const OLD_DAYS = 7;          // 생성 후 7일 넘은 할일 = 빨간 점
  const ANCIENT_DAYS = 365;    // 1년 넘은 할일 = '오래된 할일' 접힌 섹션(전체 보기에서만)
  const PERIODS = [30, 60, 90]; // 반영완료 기간 보기(데이터는 90일까지 받는다)
  const SPOT = 3;              // 히어로에 크게 보일 할일 수
  const DEFAULT_PROJECT = ((window.AGENTDM && window.AGENTDM.projects) || [])[0] || '*';
  const I = Drawer.ICON;
  const $ = id => document.getElementById(id);
  const tr = window.t;         // 일감 변수 t 가 가리는 곳에서 쓰는 번역 함수
  const post = m => { try { window.webkit.messageHandlers.dash.postMessage(m); } catch {} };
  // 잡히지 않은 JS 오류도 앱 로그로(조용히 안 되는 일이 없게)
  addEventListener('error', e => post({type: 'dashlog', msg: `JS error: ${String(e.message).slice(0, 200)} (${String(e.filename || '').split('/').pop()}:${e.lineno})`}));
  addEventListener('unhandledrejection', e => post({type: 'dashlog', msg: 'JS error (promise): ' + String(e.reason && e.reason.message || e.reason).slice(0, 200)}));
  const store = {get: k => { try { return localStorage.getItem(k); } catch { return null; } }, set: (k, v) => { try { localStorage.setItem(k, v); } catch {} }};

  // 제어 문자(예: Jira 이름에 섞인 U+0008)는 지운다 — □ 로 보이지 않게
  const clean = s => String(s ?? '').replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F�]/g, '');
  const esc = s => clean(s).replace(/[&<>"]/g, c => ({'&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;'}[c]));
  const days = iso => Math.floor((Date.now() - new Date(iso)) / 86400000);
  const md = iso => { const d = new Date(iso); return isNaN(d) ? '' : DATE.md.format(d); };
  const hm = iso => { const d = new Date(iso); return isNaN(d) ? '' : DATE.hm.format(d); };
  const proj = key => key.split('-')[0];

  let byKey = {}, ALL = [];
  let project = store.get('dashProject') || DEFAULT_PROJECT;
  let period = PERIODS.includes(+store.get('dashPeriod')) ? +store.get('dashPeriod') : 30;
  const inPeriod = t => t.status !== 'done' || t.doneDays <= period;

  const oldMeta = i => i.old ? `<span><span class="dot"></span><span class="old">${t('%@ days', i.age)}</span></span>` : '';
  const card = i => `
    <div class="card" data-opens-drawer data-key="${i.key}" tabindex="0">
      <div class="k">${i.key}</div>
      <div class="t">${esc(i.title)}</div>
      <div class="m"><span class="mono">${t('Created %@', i.created)}</span><span>${esc(i.prio)}</span>${oldMeta(i)}<span class="sn">${esc(i.statusName)}</span></div>
    </div>`;
  const row = t => `<div class="r" data-opens-drawer data-key="${t.key}" tabindex="0">${I[t.status]}<span class="k">${t.key}</span><span class="t">${esc(t.title)}</span>
    <span>${t.deploy ? `<span class="dep">${t.deploy}</span>` : oldMeta(t)}</span><span class="m">${t.updated}</span></div>`;

  $('iTodo').innerHTML = I.todo; $('iProg').innerHTML = I.progress; $('iRev').innerHTML = I.review; $('iDone').innerHTML = I.done;
  document.addEventListener('keydown', e => {   // 카드·행: Enter/Space 로도 열기
    if ((e.key === 'Enter' || e.key === ' ') && e.target.matches && e.target.matches('[data-opens-drawer][data-key]')) { e.preventDefault(); e.target.click(); }
  });
  document.addEventListener('click', e => {
    const el = e.target.closest('[data-opens-drawer][data-key]');
    if (el && byKey[el.dataset.key]) { Drawer.trigger = el; Drawer.open(byKey[el.dataset.key]); }
    const more = e.target.closest('[data-goto]'); if (more) $(more.dataset.goto).scrollIntoView({behavior: 'smooth', block: 'start'});
  });
  $('refresh').onclick = () => { $('refresh').classList.add('spin'); post({type: 'refresh'}); };

  // ── 프로젝트 선택(실제 데이터의 프로젝트 키 · 건수 = 지금 보이는 일감 수) ──
  function projectBar() {
    const count = {};
    ALL.filter(inPeriod).forEach(t => { count[t.proj] = (count[t.proj] || 0) + 1; });
    const keys = Object.keys(count).sort((a, b) => (b === DEFAULT_PROJECT) - (a === DEFAULT_PROJECT) || count[b] - count[a] || a.localeCompare(b));
    if (project !== '*' && !count[project]) project = count[DEFAULT_PROJECT] ? DEFAULT_PROJECT : '*';
    $('proj').innerHTML = [['*', t('All'), ALL.filter(inPeriod).length], ...keys.map(k => [k, k, count[k]])]
      .map(([k, label, n]) => `<button role="tab" aria-selected="${k === project}" class="${k === project ? 'on' : ''}" data-proj="${k}">${label}<i>${n}</i></button>`).join('');
  }
  $('proj').addEventListener('click', e => {
    const b = e.target.closest('[data-proj]'); if (!b) return;
    project = b.dataset.proj; store.set('dashProject', project);
    Drawer.close(); paint();
  });

  function render(json) {
    ALL = (json.issues || []).map(i => {
      const age = days(i.created);
      return {...i, title: clean(i.title), reporter: clean(i.reporter), statusName: clean(i.statusName),
        comments: (i.comments || []).map(c => ({...c, who: clean(c.who), text: clean(c.text)})),
        proj: proj(i.key), createdIso: i.created, updatedIso: i.updated, created: md(i.created), updated: md(i.updated),
        doneIso: i.doneAt || i.updated, doneDays: days(i.doneAt || i.updated),
        age, old: i.status === 'todo' && age >= OLD_DAYS, oldAfter: i.status === 'todo' ? OLD_DAYS : 1e9};
    }).filter(i => i.status !== 'done' || i.doneDays <= Math.max(...PERIODS));
    byKey = Object.fromEntries(ALL.map(t => [t.key, t]));
    paint();
    $('upd').textContent = json.updatedAt ? t('Updated %@', `${md(json.updatedAt)} ${hm(json.updatedAt)}`) : t('Not loaded yet');
    $('src').textContent = json.source === 'file' ? t('File') : 'Jira';
    $('warn').hidden = !json.error; $('warn').title = json.error || '';
    $('refresh').classList.remove('spin');
    if (Drawer.current && byKey[Drawer.current.key]) Drawer.open(byKey[Drawer.current.key]);
  }

  function paint() {
    projectBar();
    const all = project === '*';
    const issues = (all ? ALL : ALL.filter(t => t.proj === project)).filter(inPeriod);
    const by = s => issues.filter(t => t.status === s);
    const todoAll = by('todo').sort((a, b) => a.createdIso < b.createdIso ? -1 : 1);   // 오래된 것부터
    // 1년 넘은 할일은 전체 보기에서만 접힌 섹션으로
    const ancient = all ? todoAll.filter(t => t.age >= ANCIENT_DAYS) : [];
    const todo = todoAll.filter(t => !ancient.includes(t));
    $('todoN').textContent = todo.length;
    const oldest = todo.filter(t => t.old)[0];
    $('todoSub').innerHTML = !todo.length ? (ancient.length ? t('Nothing recent · Stale %@', `<span class="mono">${ancient.length}</span>`) : t('You’re all caught up'))
      : oldest ? `<span class="dot"></span>${t('%@ · waiting %@', `<span class="mono">${oldest.key}</span>`, `<span class="old">${t('%@ days', oldest.age)}</span>`)}` : t('Newest %@', `<span class="mono">${todo[todo.length - 1].key}</span>`);
    // 히어로: 할일 카드 크게(오래된 것부터 최대 3장), 더 있으면 '할일 N개 더 보기'
    $('spot').innerHTML = todo.slice(0, SPOT).map(card).join('')
      + (todo.length > SPOT ? `<div class="more" data-goto="todoSect">${t('Show %@ more', todo.length - SPOT)}</div>` : '')
      + (!todo.length ? `<div class="none">${all ? t('Nothing to do here.') : t('Nothing to do in %@.', project)}</div>` : '');
    $('nTodo').textContent = todo.length; $('nProg').textContent = by('progress').length; $('nRev').textContent = by('review').length; $('nDone').textContent = by('done').length;
    $('todoGrid').innerHTML = todo.map(card).join('') || `<div class="empty">${t('Nothing to do')}</div>`;
    $('oldBox').hidden = !ancient.length; $('nOld').textContent = ancient.length; $('oldRows').innerHTML = ancient.map(row).join('');
    $('progRows').innerHTML = by('progress').map(row).join('') || `<div class="empty r">${t('None')}</div>`;
    $('revRows').innerHTML = by('review').map(row).join('') || `<div class="empty r">${t('None')}</div>`;
    // 반영완료: 선택 기간 · 최신순 · 30일은 날짜별, 60/90일은 주별 구분선
    const done = by('done').sort((a, b) => a.doneIso < b.doneIso ? 1 : -1);
    const groups = [];
    for (const t of done) {
      const d = new Date(t.doneIso);
      let gk, label;
      if (period <= 30) { gk = d.toDateString(); label = `<b>${DATE.wd.format(d)}</b>`; }
      else { const m = new Date(d); m.setHours(0, 0, 0, 0); m.setDate(m.getDate() - ((m.getDay() + 6) % 7)); const e = new Date(m); e.setDate(m.getDate() + 6);
        gk = m.toDateString(); label = `<b>${t('Week of %@ – %@', DATE.md.format(m), DATE.md.format(e))}</b>`; }
      let g = groups[groups.length - 1]; if (!g || g.k !== gk) groups.push(g = {k: gk, label, items: []}); g.items.push(t);
    }
    $('doneRows').innerHTML = groups.map(g => `<div class="grp">${g.label}<span class="mono">${g.items.length}</span></div><div class="rows">${g.items.map(row).join('')}</div>`).join('')
      || `<div class="rows"><div class="empty r">${t('Nothing shipped in the last %@ days', period)}</div></div>`;
    document.querySelectorAll('#period button').forEach(b => b.classList.toggle('on', +b.dataset.days === period));
    window.__markSel && window.__markSel();
    // 배포 흐름: 선택한 프로젝트 일감 중 그 단계까지 간 수(master 는 final·develop 에도 센다)
    const order = {develop: 0, final: 1, master: 2}, c = [0, 0, 0];
    issues.forEach(t => { if (t.deploy in order) for (let k = 0; k <= order[t.deploy]; k++) c[k]++; });
    $('dDev').textContent = c[0]; $('dFin').textContent = c[1]; $('dMas').textContent = c[2];
  }

  // 기간 선택(summary 안이라 접기/펼치기는 막는다)
  $('period').addEventListener('click', e => {
    e.preventDefault(); e.stopPropagation();
    const b = e.target.closest('[data-days]'); if (!b) return;
    period = +b.dataset.days; store.set('dashPeriod', period); $('doneBox').open = true; paint();
  });

  // ── Drawer 첨부 이미지: 앱이 받아 로컬 경로(../data/attachments/…)로 넘겨 준다(토큰은 웹뷰에 없다) ──
  const imgCache = {};     // key → [{id,name,mime,thumb?}]
  const isImg = a => (a.mime || '').startsWith('image/');
  function renderAtt(t) {
    const box = $('dAtt'), atts = t.attachments || [], imgs = atts.filter(isImg).slice(0, 10), files = atts.filter(a => !isImg(a));
    if (!imgs.length) return;   // 이미지가 없으면 drawer.js 기본(파일명) 그대로
    box.className = 'thumbs imgs';
    const got = imgCache[t.key];
    box.innerHTML = imgs.map((a, i) => {
      const g = got && got.find(x => x.id === a.id);
      if (!got) return `<div class="im sk" title="${esc(a.name)}"></div>`;
      if (!g || !g.thumb) return `<div class="im fail">${esc(a.name)}</div>`;
      return `<div class="im" data-lb="${i}" title="${esc(a.name)}"><img src="../data/${g.thumb}" alt="${esc(a.name)}" onerror="this.parentNode.className='im fail';this.parentNode.textContent=this.alt"><span class="nm">${esc(a.name)}</span></div>`;
    }).join('') + (files.length ? `<div class="files">${tr('Other attachments (%@): %@', files.length, files.map(f => esc(f.name)).join(', '))}</div>` : '');
    if (!got) post({type: 'attachments', key: t.key, atts: imgs.map(a => ({id: a.id, name: a.name, mime: a.mime, size: a.size}))});
  }
  window.dashAttachments = (key, list) => { imgCache[key] = list; if (Drawer.current && Drawer.current.key === key) renderAtt(Drawer.current); };
  // 선택된 카드·행 표시(앰버)
  const markSel = () => document.querySelectorAll('main [data-key], #spot [data-key]').forEach(el => el.classList.toggle('sel', !!Drawer.current && el.dataset.key === Drawer.current.key));
  const prevOpen = Drawer.onOpen, prevClose = Drawer.onClose;
  Drawer.onOpen = t => { prevOpen && prevOpen(t); $('dAtt').className = 'thumbs'; renderAtt(t); markSel(); };
  Drawer.onClose = () => { prevClose && prevClose(); markSel(); };
  window.__markSel = markSel;

  // 라이트박스: ←→ · ESC · 원본은 앱이 받아 온다
  const lb = $('lb'), lbImg = lb.querySelector('img'), fullCache = {};
  let lbList = [], lbIdx = 0, lbKey = '';
  function lbShow() {
    const a = lbList[lbIdx]; if (!a) return;
    const full = fullCache[lbKey + '/' + a.id];
    lbImg.src = '../data/' + (full || a.thumb); lb.querySelector('.cap').textContent = `${a.name} · ${lbIdx + 1}/${lbList.length}`;
    lb.querySelector('.ld').hidden = !!full;
    if (!full) post({type: 'full', key: lbKey, id: a.id, mime: a.mime, name: a.name});
    lb.querySelector('.prev').style.visibility = lbList.length > 1 ? '' : 'hidden'; lb.querySelector('.next').style.visibility = lbList.length > 1 ? '' : 'hidden';
  }
  window.dashFull = (key, id, path) => {
    if (path) fullCache[key + '/' + id] = path;
    const a = lbList[lbIdx]; if (lb.classList.contains('open') && key === lbKey && a && a.id === id) { if (path) lbImg.src = '../data/' + path; lb.querySelector('.ld').hidden = true; }
  };
  $('dAtt').addEventListener('click', e => {
    const el = e.target.closest('[data-lb]'); if (!el || !Drawer.current) return;
    lbKey = Drawer.current.key; lbList = (imgCache[lbKey] || []).filter(x => x.thumb); lbIdx = Math.max(0, lbList.findIndex(x => x.id === (imgCache[lbKey].filter(isImg)[+el.dataset.lb] || {}).id));
    lb.classList.add('open'); lbShow();
  });
  const lbClose = () => lb.classList.remove('open');
  lb.querySelector('.x').onclick = lbClose;
  lb.querySelector('.prev').onclick = () => { lbIdx = (lbIdx - 1 + lbList.length) % lbList.length; lbShow(); };
  lb.querySelector('.next').onclick = () => { lbIdx = (lbIdx + 1) % lbList.length; lbShow(); };
  lb.addEventListener('click', e => { if (e.target === lb) lbClose(); });
  addEventListener('keydown', e => {   // 라이트박스가 열려 있으면 ESC 는 라이트박스만 닫는다
    if (!lb.classList.contains('open')) return;
    if (e.key === 'ArrowLeft') lb.querySelector('.prev').click();
    else if (e.key === 'ArrowRight') lb.querySelector('.next').click();
  }, true);

  // ── Jira 쓰기(오너가 누를 때만) · 앱(Swift)이 인증해서 보낸다 ──
  let reqN = 0; const pending = {};
  const jira = (op, args) => new Promise((res, rej) => { const req = ++reqN; pending[req] = {res, rej}; post({type: 'jira', op, req, ...args}); });
  window.dashJira = (req, ok, v) => { const p = pending[req]; if (!p) return; delete pending[req]; ok ? p.res(v) : p.rej(v); };
  window.__jiraTest = jira;   // 시험용

  // 상태 전환: 배지 → 가능한 전환 목록 → 한 번 확인 → POST
  const menu = $('trMenu'), stat = $('dStat');
  const closeMenu = () => { menu.hidden = true; stat.setAttribute('aria-expanded', 'false'); };
  // 앱 로그(last.log)로 남길 진단 한 줄 — 토큰 같은 건 없다(키·짧은 메시지만)
  const dlog = (msg, key) => post({type: 'dashlog', msg: String(msg).slice(0, 300), key: key || (Drawer.current && Drawer.current.key) || ''});
  // 메뉴 안 동작(항목 고르기 · 취소 · 바꾸기 · 닫기)은 pointerdown 에서 처리한다(멘션 목록처럼).
  // click 은 누른 요소와 뗀 요소가 같아야 생기는데, 처리 중 메뉴 내용을 바꾸면 WebKit 이 click 을 버리거나
  // 대상이 Drawer 밖(공통 조상)으로 잡혀 Drawer 가 닫힐 수 있다. 키보드·손쉬운 사용(AX press)은 click 만 오므로 click 도 받는다.
  let menuAct = null, pdAt = 0;
  const ACT = '.it[data-i], [data-no], [data-yes]';
  menu.addEventListener('pointerdown', e => {
    if (e.button !== 0 || !menuAct) return;
    const a = e.target.closest(ACT); if (!a) return;
    e.preventDefault(); pdAt = Date.now(); menuAct(e);
  });
  menu.addEventListener('click', e => { if (Date.now() - pdAt < 1000) return; if (menuAct) menuAct(e); });
  async function openMenu() {
    const t = Drawer.current; if (!t) { dlog('status menu aborted: no open issue (Drawer.current is empty)'); return; }
    menuAct = null;
    menu.hidden = false; stat.setAttribute('aria-expanded', 'true');
    menu.innerHTML = `<div class="msg">${tr('Loading statuses…')}</div>`;
    try {
      const list = await jira('transitions', {key: t.key});
      if (!Drawer.current || Drawer.current.key !== t.key) return;
      menu.innerHTML = list.length ? list.map((x, i) => x.required.length
        ? `<div class="it dis">${esc(x.name)}<span class="to">→ ${esc(x.to)}</span></div><div class="note">${tr('This one needs extra fields (%@), so it can’t be changed here', esc(x.required.join(', ')))} · <a href="${t.url}" target="_blank">${tr('Open in Jira ↗')}</a></div>`
        : `<div class="it" data-i="${i}">${esc(x.name)}<span class="to">→ ${esc(x.to)}</span></div>`).join('')
        : `<div class="msg">${tr('No status changes available right now')}</div>`;
      menuAct = e => {
        const it = e.target.closest('.it[data-i]'); if (!it) return;
        const x = list[+it.dataset.i];
        dlog(`status menu: picked ${x.name} → asking to confirm`, t.key);
        menu.innerHTML = `<div class="ask">${tr('Change %@ → %@?', `<b>${esc(t.statusName)}</b>`, `<b>${esc(x.to)}</b>`)}</div><div class="btns"><button data-no>${tr('Cancel')}</button><button class="pri" data-yes>${tr('Change')}</button></div>`;
        menuAct = async e2 => {
          if (e2.target.closest('[data-no]')) { dlog('status menu: cancelled', t.key); return closeMenu(); }
          if (!e2.target.closest('[data-yes]')) return;
          dlog(`status menu: confirmed → requesting ${x.to}`, t.key);
          menu.innerHTML = `<div class="msg">${tr('Changing…')}</div>`;
          try {
            await jira('transition', {key: t.key, id: x.id, from: t.statusName, to: x.to});
            const it2 = byKey[t.key]; if (it2) { it2.statusName = x.to; it2.status = x.bucket; }
            closeMenu(); paint(); Drawer.open(byKey[t.key] || t); toast(`${t.key} → ${x.to}`);
            post({type: 'refresh'});
          } catch (m) { dlog('status menu: change failed ' + m, t.key); menu.innerHTML = `<div class="err">${tr('Couldn’t change it: %@', esc(m))}</div><div class="btns"><a href="${t.url}" target="_blank" style="color:var(--t2);font-size:12px;margin-right:auto;align-self:center">${tr('Open in Jira ↗')}</a><button data-no>${tr('Close')}</button></div>`;
            menuAct = e3 => { if (e3.target.closest('[data-no]')) closeMenu(); }; }
        };
      };
    } catch (m) { menu.innerHTML = `<div class="err">${tr('Couldn’t load: %@', esc(m))}</div>`; }
  }
  const toggleMenu = () => {
    if (!menu.hidden) return closeMenu();
    openMenu().catch(e => { dlog('status menu error: ' + (e && e.message || e)); menu.hidden = false; menu.innerHTML = `<div class="err">${t('Couldn’t open the menu: %@', esc(e && e.message || e))}</div>`; });
  };
  stat.addEventListener('click', toggleMenu);
  $('dEx').addEventListener('click', e => { if (e.currentTarget.classList.contains('is-status')) { e.stopPropagation(); toggleMenu(); } });
  stat.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); stat.click(); } });

  // 댓글: 여러 줄 · ⌘Enter · @멘션 자동완성 → ADF
  const cin = $('cmtIn'), send = $('cmtSend'), hint = $('cmtHint'), mbox = $('mention');
  let mentions = {}, mList = [], mIdx = 0, mTimer = 0, sending = false;
  const upd = () => { send.disabled = sending || !cin.value.trim(); };
  function toADF(text) {
    const names = Object.keys(mentions).sort((a, b) => b.length - a.length).map(n => n.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
    const re = new RegExp((names.length ? `(@(?:${names.join('|')}))|` : '') + '(\\*\\*[^*\\n]+\\*\\*)', 'g');
    const inline = line => {
      const out = []; let last = 0, m;
      re.lastIndex = 0;
      while ((m = re.exec(line))) {
        if (m.index > last) out.push({type: 'text', text: line.slice(last, m.index)});
        if (names.length && m[1]) out.push({type: 'mention', attrs: {id: mentions[m[1].slice(1)], text: m[1]}});
        else out.push({type: 'text', text: m[0].slice(2, -2), marks: [{type: 'strong'}]});
        last = m.index + m[0].length;
      }
      if (last < line.length) out.push({type: 'text', text: line.slice(last)});
      return out;
    };
    const paras = text.trim().split(/\n{2,}/).map(p => {
      const content = [];
      p.split('\n').forEach((ln, i) => { if (i) content.push({type: 'hardBreak'}); content.push(...inline(ln)); });
      return {type: 'paragraph', content};
    });
    return {type: 'doc', version: 1, content: paras};
  }
  window.__toADF = (t, m) => { const keep = mentions; mentions = m || {}; const r = toADF(t); mentions = keep; return r; };
  const atQuery = () => { const v = cin.value.slice(0, cin.selectionStart); const m = v.match(/(^|\s)@([^\s@]{0,20})$/); return m ? m[2] : null; };
  function showMentions() {
    mbox.hidden = false;
    mbox.innerHTML = mList.length ? mList.map((u, i) => `<div class="u ${i === mIdx ? 'on' : ''}" data-i="${i}">${esc(u.name)}</div>`).join('') : `<div class="msg">${t('Searching people…')}</div>`;
  }
  function pick(u) {
    const pos = cin.selectionStart, before = cin.value.slice(0, pos).replace(/@([^\s@]{0,20})$/, '@' + u.name + ' ');
    cin.value = before + cin.value.slice(pos); cin.selectionStart = cin.selectionEnd = before.length;
    mentions[u.name] = u.id; mbox.hidden = true; upd(); cin.focus();
  }
  mbox.addEventListener('mousedown', e => { const el = e.target.closest('.u'); if (el) { e.preventDefault(); pick(mList[+el.dataset.i]); } });
  cin.addEventListener('input', () => {
    upd(); hint.textContent = ''; hint.className = 'hint';
    const q = atQuery(); clearTimeout(mTimer);
    if (q === null || !Drawer.current) { mbox.hidden = true; return; }
    mList = []; mIdx = 0; showMentions();
    const key = Drawer.current.key;
    mTimer = setTimeout(async () => { try { mList = await jira('users', {key, q}); mIdx = 0; atQuery() !== null ? showMentions() : (mbox.hidden = true);
      if (!mList.length) mbox.innerHTML = `<div class="msg">${t('No one found')}</div>`; } catch { mbox.hidden = true; } }, 250);
  });
  cin.addEventListener('keydown', e => {
    if (!mbox.hidden && mList.length && ['ArrowDown', 'ArrowUp', 'Enter', 'Tab', 'Escape'].includes(e.key)) {
      if (e.key === 'Escape') return;   // ESC 는 레이어 순서대로(아래 Drawer.layers)
      e.preventDefault(); e.stopPropagation();
      if (e.key === 'ArrowDown') mIdx = (mIdx + 1) % mList.length; else if (e.key === 'ArrowUp') mIdx = (mIdx - 1 + mList.length) % mList.length; else return pick(mList[mIdx]);
      return showMentions();
    }
    if (e.key === 'Enter' && (e.metaKey || e.ctrlKey)) { e.preventDefault(); sendComment(); }
  });
  async function sendComment() {
    const t = Drawer.current, text = cin.value.trim(); if (!t || !text || sending) return;
    sending = true; upd(); hint.textContent = tr('Sending…'); hint.className = 'hint';
    try {
      const r = await jira('comment', {key: t.key, adf: toADF(text)});
      const it = byKey[t.key] || t; it.comments = [...(it.comments || []), {id: r.id, who: r.who || tr('You'), when: r.when || tr('just now'), text, mine: true}];
      cin.value = ''; mentions = {}; hint.textContent = ''; delete drafts[t.key];
      renderComments(it);
      toast(tr('Comment added'), async () => {
        try { await jira('deleteComment', {key: t.key, id: r.id}); it.comments = it.comments.filter(c => c.id !== r.id); renderComments(it); toast(tr('Comment removed')); }
        catch (m) { toast(tr('Couldn’t undo: %@', m)); }
      });
    } catch (m) { hint.textContent = tr('Couldn’t send: %@', m); hint.className = 'hint err'; }
    sending = false; upd();
  }
  send.addEventListener('click', sendComment);
  function renderComments(t) {
    if (!Drawer.current || Drawer.current.key !== t.key) return;
    const det = details[t.key] && details[t.key].data;
    if (det) {   // Jira 원문(HTML) 댓글 + 방금 단 내 댓글
      const mine = (t.comments || []).filter(c => c.mine), all = det.comments, hidden = details[t.key].showAll ? 0 : Math.max(0, all.length - 20);
      $('dCmt').innerHTML = (hidden ? `<button class="morecmt" data-more>${tr('Show %@ earlier comments', hidden)}</button>` : '') + all.slice(hidden).map(c => `<div class="cmt"><div class="who">${esc(c.who)} · ${esc(c.when)}</div><div class="rich">${cleanHTML(c.html)}</div></div>`).join('')
        + mine.map(c => `<div class="cmt new"><div class="who">${esc(c.who)} · ${esc(c.when)}</div>${esc(c.text).replace(/\*\*([^*\n]+)\*\*/g, '<b>$1</b>').replace(/\n/g, '<br>')}</div>`).join('')
        || `<div class="dw-empty">${tr('No comments')}</div>`;
      wireImages(t.key, $('dCmt'));
      const m = $('dCmt').querySelector('[data-more]'); if (m) m.onclick = e => { e.stopPropagation(); details[t.key].showAll = true; renderComments(t); };
      return;
    }
    // 본문을 받기 전: 잘라내지 않고 받는 중 표시만(목록 데이터의 댓글은 요약본이라 쓰지 않는다)
    $('dCmt').innerHTML = (t.comments || []).filter(c => c.mine).map(c => `<div class="cmt ${c.mine ? 'new' : ''}"><div class="who">${esc(c.who)} · ${esc(c.when)}</div>${esc(c.text).replace(/\*\*([^*\n]+)\*\*/g, '<b>$1</b>').replace(/\n/g, '<br>')}</div>`).join('') || `<div class="dw-loading">${tr('Loading comments…')}</div>`;
  }
  // ── Drawer 본문: Jira 화면처럼(살균한 원문 HTML), 인라인 이미지는 그 자리에 원본으로 ──
  const details = {};          // key → {data, paths:{id:path}}
  const BLANK = 'data:image/gif;base64,R0lGODlhAQABAAAAACH5BAEKAAEALAAAAAABAAEAAAICTAEAOw==';
  // 한 번 더 살균(앱에서도 했지만 웹뷰 쪽에서도): 위험 요소·on* 속성·javascript: 링크 제거
  function cleanHTML(html) {
    const tpl = document.createElement('template'); tpl.innerHTML = html || '';
    tpl.content.querySelectorAll('script,style,iframe,object,embed,form,link,meta,base,frame,frameset,input,button,textarea,select,svg,math').forEach(n => n.remove());
    tpl.content.querySelectorAll('*').forEach(n => [...n.attributes].forEach(a => {
      const v = a.value.trim().toLowerCase();
      if (/^on/i.test(a.name) || ['srcset', 'formaction'].includes(a.name) || (['href', 'src'].includes(a.name) && /^(javascript|vbscript|data):/.test(v))) n.removeAttribute(a.name);
      if (n.tagName === 'IMG' && a.name === 'src') n.removeAttribute('src');   // 이미지는 data-att 로만(앱이 로컬 경로를 넣는다)
    }));
    tpl.content.querySelectorAll('a').forEach(a => { a.target = '_blank'; a.rel = 'noopener'; });
    return tpl.innerHTML;
  }
  const attOf = (key, id) => ((details[key] || {}).data || {attachments: []}).attachments.find(a => a.id === id);
  // 자리 잡은 스켈레톤(비율 유지) → 원본 받으면 교체
  function wireImages(key, root) {
    root.querySelectorAll('img[data-att]').forEach(img => {
      const id = img.dataset.att, a = attOf(key, id), have = details[key].paths[id];
      img.alt = a ? a.name : '';
      // 비율(썸네일로 잰 값)로 자리를 먼저 잡는다 — 받는 동안엔 폭 100%, 받으면 원래 크기(최대 Drawer 폭)
      img.removeAttribute('style'); img.removeAttribute('height');
      if (a && a.w && a.h) img.style.aspectRatio = `${a.w} / ${a.h}`;
      if (have) { img.src = '../data/' + have; img.classList.remove('sk'); }
      else { img.src = BLANK; img.classList.add('sk'); img.style.width = '100%'; loadImage(key, id, img); }
    });
  }
  const loading = {};
  function loadImage(key, id, img) {
    const k = key + '/' + id;
    (loading[k] ||= jira('image', {key, id, mime: (attOf(key, id) || {}).mime || '', name: (attOf(key, id) || {}).name || '', size: (attOf(key, id) || {}).size || 0})
      .then(r => { details[key].paths[id] = r.path; fullCache[k] = r.path; return r.path; }))
      .then(p => { document.querySelectorAll(`#drawer img[data-att="${id}"]`).forEach(i => { i.src = '../data/' + p; i.classList.remove('sk'); i.style.width = ''; }); })
      .catch(() => { document.querySelectorAll(`#drawer img[data-att="${id}"]`).forEach(i => { const s = document.createElement('span'); s.className = 'img-fail'; s.textContent = i.alt || t('Image'); i.replaceWith(s); }); });
  }
  function renderDetail(t) {
    const d = details[t.key].data;
    $('dSumBox').hidden = true; $('dAttBox').hidden = true; $('dBodyBox').hidden = false;
    $('dBody').innerHTML = cleanHTML(d.desc) || `<div class="dw-empty">${tr('No description')}</div>`;
    const rest = d.attachments.filter(a => !a.inline && (a.mime || '').startsWith('image/'));
    $('dImgs').innerHTML = rest.map(a => `<figure><img data-att="${a.id}"><figcaption>${esc(a.name)}</figcaption></figure>`).join('');
    const files = d.attachments.filter(a => !(a.mime || '').startsWith('image/'));
    $('dFiles').innerHTML = files.map(a => `<span title="${esc(a.name)}">📎 ${esc(a.name)}</span>`).join('');
    wireImages(t.key, $('dBody')); wireImages(t.key, $('dImgs'));
    renderComments(t);
  }
  function loadDetail(t) {
    if (details[t.key] && details[t.key].upd === t.updated) return renderDetail(t);   // Jira에서 바뀌면(updated) 다시 받는다
    $('dBodyBox').hidden = false; $('dSumBox').hidden = true; $('dAttBox').hidden = true;
    $('dBody').innerHTML = `<div class="dw-loading">${tr('Loading from Jira…')}</div>`; $('dImgs').innerHTML = ''; $('dFiles').innerHTML = '';
    jira('detail', {key: t.key}).then(d => { details[t.key] = {data: d, paths: (details[t.key] || {}).paths || {}, upd: t.updated}; if (Drawer.current && Drawer.current.key === t.key) renderDetail(Drawer.current); })
      .catch(m => { if (Drawer.current && Drawer.current.key === t.key) {
        $('dBody').innerHTML = `<div class="dw-loading">${tr('Couldn’t load the description (%@)', esc(m))} · <a href="${t.url}" target="_blank">${tr('Open in Jira ↗')}</a></div>`; $('dCmt').innerHTML = ''; } });
  }
  // 본문·댓글 이미지 클릭 → 라이트박스(크게)
  $('drawer').addEventListener('click', e => {
    const img = e.target.closest('.rich img[data-att], .imgs-full img[data-att]'); if (!img || img.classList.contains('sk') || !Drawer.current) return;
    lbKey = Drawer.current.key;
    const all = [...document.querySelectorAll('#drawer .rich img[data-att]:not(.sk), #drawer .imgs-full img[data-att]:not(.sk)')];
    const seen = new Set(); lbList = all.map(i => i.dataset.att).filter(id => !seen.has(id) && seen.add(id)).map(id => ({id, name: (attOf(lbKey, id) || {}).name || '', mime: '', thumb: details[lbKey].paths[id]}));
    lbIdx = Math.max(0, lbList.findIndex(x => x.id === img.dataset.att)); lb.classList.add('open'); lbShow();
  });
  // 폭 조절: 왼쪽 가장자리 드래그 420~900px(기억)
  const W_MIN = 420, W_MAX = 900;
  const setW = w => { w = Math.round(Math.max(W_MIN, Math.min(W_MAX, w))); document.documentElement.style.setProperty('--dw-w', w + 'px'); return w; };
  const savedW = +store.get('dashDrawerW'); if (savedW) setW(savedW);
  $('dwResize').addEventListener('pointerdown', e => {
    e.preventDefault(); e.stopPropagation(); const h = e.currentTarget; h.setPointerCapture(e.pointerId); document.body.classList.add('dw-resizing');
    const move = ev => setW(innerWidth - ev.clientX - 12);
    const up = ev => { h.removeEventListener('pointermove', move); h.removeEventListener('pointerup', up); document.body.classList.remove('dw-resizing'); store.set('dashDrawerW', setW(innerWidth - ev.clientX - 12)); };
    h.addEventListener('pointermove', move); h.addEventListener('pointerup', up);
  });
  window.__setDrawerW = w => store.set('dashDrawerW', setW(w));

  // 되돌리기 토스트(5초)
  const tbox = $('dwToast'); let tTimer = 0;
  function toast(msg, undo) {
    clearInterval(tTimer); tbox.hidden = false;
    let n = 5;
    const draw = () => { tbox.innerHTML = `<span>${esc(msg)}</span>` + (undo ? `<span class="mono">${t('%@s', n)}</span><button data-undo>${t('Undo')}</button>` : ''); };
    draw();
    tbox.onclick = e => { if (e.target.closest('[data-undo]') && undo) { clearInterval(tTimer); tbox.hidden = true; undo(); } };
    tTimer = setInterval(() => { n--; if (n <= 0) { clearInterval(tTimer); tbox.hidden = true; } else draw(); }, 1000);
    if (!undo) { clearInterval(tTimer); tTimer = setTimeout(() => { tbox.hidden = true; }, 2500); }
  }
  // ESC 단계: 라이트박스 → 상태 메뉴 → 멘션 목록 → Drawer
  Drawer.layers.push({open: () => lb.classList.contains('open'), close: lbClose},
                     {open: () => !menu.hidden, close: closeMenu},
                     {open: () => !mbox.hidden, close: () => { mbox.hidden = true; }});
  // 작성 중 댓글은 일감별로 임시 보관(닫거나 다른 일감으로 바꿔도, 다시 열면 복원)
  const drafts = {};
  let lastKey = '';
  const saveDraft = () => { if (lastKey) drafts[lastKey] = {text: cin.value, mentions: {...mentions}}; };
  const prevOpen2 = Drawer.onOpen;
  Drawer.onOpen = t => {
    prevOpen2 && prevOpen2(t);
    $('dEx').classList.toggle('is-status', !t.example && !!t.statusName && $('dEx').textContent === t.statusName);
    $('dEx').title = $('dEx').classList.contains('is-status') ? tr('Change status') : '';
    $('cmtBox').hidden = false;
    if (t.key !== lastKey) {
      saveDraft(); closeMenu(); mbox.hidden = true; hint.textContent = ''; tbox.hidden = true; lastKey = t.key;
      const d = drafts[t.key]; cin.value = d ? d.text : ''; mentions = d ? {...d.mentions} : {};
    }
    $('dSumBox').hidden = true; $('dAttBox').hidden = true;
    renderComments(t); upd(); loadDetail(t);
  };
  const prevClose2 = Drawer.onClose;
  Drawer.onClose = () => { saveDraft(); closeMenu(); mbox.hidden = true; lbClose(); lastKey = ''; prevClose2 && prevClose2(); };
  window.__drafts = drafts;

  window.dashLoad = json => { try { render(typeof json === 'string' ? JSON.parse(json) : json); } catch (e) { console.error(e); $('warn').hidden = false; $('warn').title = String(e); } };
  window.dashRefreshing = on => $('refresh').classList.toggle('spin', !!on);
  window.dashPause = () => {};   // 예전 앱 호환(3D 가 없어 멈출 것이 없다)
  window.dashProject = p => { project = p; store.set('dashProject', p); paint(); };

  // 첫 데이터: 앱이 넣어 주기 전엔 data/jira.json — 브라우저로 직접 열어도 보이게
  if (window.__initialData) render(window.__initialData);
  else fetch('../data/jira.json').then(r => r.json()).then(render).catch(() => render({issues: [], error: t('No data')}));
})();
