// 상세 Drawer (재사용용, v2). 3D·색에 묶이지 않는다 — 색은 drawer.css 의 --dw-* 변수로.
// 사용: <link rel="stylesheet" href="parts/drawer.css"> + drawer.html 마크업 + 이 파일.
//   Drawer.open(티켓)  Drawer.close()  Drawer.onOpen = t => {}  Drawer.onClose = () => {}
// 티켓: {key, title, status:'todo'|'progress'|'review'|'done', prio, created, updated, age, deploy, example, desc}
// 열리면 <body class="dopen">, 할일이면 Drawer 에 .is-todo (강조색은 그때만).
// 닫기: ✕ · Esc · Drawer 바깥 클릭(호스트가 data-opens-drawer 요소를 누른 경우는 제외).
(function () {
  const STATUS = {todo: '할 일', progress: '작업 중', review: '리뷰 요청', done: '반영완료'};
  const ICON = {   // 상태는 색이 아니라 아이콘 모양으로 구분
    todo: '<svg width="12" height="12" viewBox="0 0 12 12"><circle cx="6" cy="6" r="4.5" fill="none" stroke="currentColor" stroke-width="1.5"/></svg>',
    progress: '<svg width="12" height="12" viewBox="0 0 12 12"><circle cx="6" cy="6" r="4.5" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M6 1.5a4.5 4.5 0 0 1 0 9z" fill="currentColor"/></svg>',
    review: '<svg width="12" height="12" viewBox="0 0 12 12"><circle cx="6" cy="6" r="4.5" fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M6 1.5a4.5 4.5 0 1 1-4.5 4.5H6z" fill="currentColor"/></svg>',
    done: '<svg width="12" height="12" viewBox="0 0 12 12"><circle cx="6" cy="6" r="5.25" fill="currentColor"/><path d="M3.6 6.2l1.6 1.6 3.2-3.4" fill="none" stroke="var(--dw-bg-solid,#12161B)" stroke-width="1.5"/></svg>',
  };
  // 데이터가 없을 때 보이는 예시(실제 일감 아님)
  const INFO = {
    'DEMO-1': {as: '예시: 버튼을 두 번 누르면 요청이 두 번 감.', to: '예시: 요청 중에는 버튼을 잠근다.', cmts: [['리뷰어', '01/02', '확인했어요.']], att: 0, reporter: '예시'},
  };
  const $ = id => document.getElementById(id);
  const el = $('drawer');
  const D = {current: null, onOpen: null, onClose: null, jira: ((window.AGENTDM && window.AGENTDM.jiraSite) ? window.AGENTDM.jiraSite.replace(/\/$/, '') + '/browse/' : ''), STATUS, ICON, INFO};

  D.open = function (t) {
    // 실제 데이터(t.as/t.to/t.comments/t.attachments/t.reporter)가 있으면 그것, 없으면 예시(INFO)
    const real = 'comments' in t || 'desc' in t;
    const inf = real ? {as: t.as || t.desc, to: t.to, cmts: (t.comments || []).map(c => [c.who, c.when, c.text]),
      att: (t.attachments || []).length, attNames: (t.attachments || []).map(a => a.name), reporter: t.reporter} : (INFO[t.key] || {});
    D.current = t;
    el.classList.toggle('is-todo', t.status === 'todo');
    $('dKey').textContent = t.key;
    $('dTitle').textContent = t.title;
    $('dStat').innerHTML = `${ICON[t.status]}<span>${STATUS[t.status]}</span>`;
    $('dPrio').textContent = t.prio;
    $('dEx').textContent = t.example ? '예시 일감' : real ? (t.statusName || '') : '설명·댓글 예시';
    $('dEx').style.display = $('dEx').textContent ? '' : 'none';
    $('dPeople').textContent = `${(window.AGENTDM && window.AGENTDM.ownerName) || '나'} / ${inf.reporter || '—'}`;
    const old = t.oldAfter != null ? t.age >= t.oldAfter : t.age > 10;
    $('dDate').innerHTML = `${t.created} / ${t.updated}` + (old ? ` <span class="dw-old">· ${t.age}일째</span>` : '');
    ['develop', 'final', 'master'].forEach((d, i) => {
      const on = t.deploy && ['develop', 'final', 'master'].indexOf(t.deploy) >= i;
      const n = $('p' + i); n.className = on ? 'on' : ''; n.textContent = (on ? '✓ ' : '') + d;
    });
    $('dAs').textContent = inf.as || t.desc || '—';
    $('dTo').textContent = inf.to || '—';
    $('dTo').parentElement.classList.toggle('no-to', !inf.to);
    $('dTo').parentElement.querySelector('b').textContent = inf.to ? 'AS-IS' : '요약';
    $('dCmt').innerHTML = (inf.cmts || []).slice(-2).map(([w, d, m]) => `<div class="cmt"><div class="who">${w} · ${d}</div>${m}</div>`).join('')
      || '<div class="dw-empty">댓글 없음</div>';
    $('dAtt').innerHTML = Array.from({length: Math.max(1, inf.att || 0)}, (_, i) => `<div title="${(inf.attNames || [])[i] || ''}">${inf.att ? ((inf.attNames || [])[i] || '이미지 ' + (i + 1)).slice(0, 14) : '첨부 없음'}</div>`).join('');
    $('dJira').href = t.url || (D.jira + t.key);
    $('dChat').href = 'agentdm://open?key=' + encodeURIComponent(t.key) + '&title=' + encodeURIComponent(t.title || '') + '&url=' + encodeURIComponent(t.url || D.jira + t.key);
    el.classList.add('open'); el.setAttribute('aria-hidden', 'false'); document.body.classList.add('dopen');
    D.onOpen && D.onOpen(t);
  };
  D.close = function () {
    if (!D.current) return;
    D.current = null;
    el.classList.remove('open'); el.setAttribute('aria-hidden', 'true'); document.body.classList.remove('dopen');
    D.onClose && D.onClose();
  };
  $('close').addEventListener('click', e => { e.stopPropagation(); D.close(); });
  // 마지막으로 누른 카드·행: 닫으면 그리로 포커스를 돌려준다
  D.trigger = null;
  const prevClose = D.close;
  D.close = function () {
    const was = !!D.current; prevClose();
    if (was && D.trigger && document.contains(D.trigger)) D.trigger.focus({preventScroll: true});
  };
  // 바깥 클릭 = 닫기. 단 카드·행(다른 일감)은 내용 교체, 버튼·입력 같은 컨트롤과 라이트박스는 제외,
  // 드래그·텍스트 선택 끝에 생기는 클릭은 무시(마스터-디테일 패턴)
  let down = null;
  // inside: 누르기가 Drawer 안에서 시작했는지(뗄 때·click 대상이 어디로 잡히든 Drawer 안 조작이면 닫지 않는다)
  addEventListener('pointerdown', e => { down = {x: e.clientX, y: e.clientY, sel: String(getSelection()), inside: el.contains(e.target)}; }, true);
  addEventListener('click', e => {
    if (!D.current || !down) return;
    const moved = Math.hypot(e.clientX - down.x, e.clientY - down.y) > 4, selected = String(getSelection()).length > 0 && String(getSelection()) !== down.sel;
    const inside = down.inside; down = null;
    // composedPath: 클릭 처리 중 대상이 DOM 에서 빠져도(예: 상태 메뉴가 innerHTML 을 바꿈) Drawer 안 클릭으로 본다
    if (moved || selected || inside || el.contains(e.target) || e.composedPath().includes(el)) return;
    if (e.target.closest('[data-opens-drawer], #lb, button, a, input, textarea, select, summary, [role=tab], [role=button]')) return;
    D.close();
  });
  // ESC: 열린 레이어를 하나씩(라이트박스 → 메뉴·멘션 → Drawer). 레이어는 호스트가 D.layers 에 넣는다(위에 있는 것 먼저)
  D.layers = [];
  addEventListener('keydown', e => {
    if (e.key !== 'Escape') return;
    for (const l of D.layers) { if (l.open()) { l.close(); e.preventDefault(); e.stopImmediatePropagation(); return; } }
    if (D.current) { e.preventDefault(); D.close(); }
  }, true);
  // 닫기는 ✕·Esc 만(바깥 클릭으로 닫지 않는다 — 다른 카드를 누르면 내용만 바뀐다)
  window.Drawer = D;
})();
