// 화면 글자: 코드·HTML 은 영어 원문(= 키), 번역은 앱 번들 <언어>.lproj/Dashboard.strings → config.js 의 AGENTDM.strings.
//   t('%@ days', 3) — %@ 자리에 차례로 넣는다(번역에서 순서를 바꾸려면 %1$@ · %2$@). 넣는 값의 HTML 이스케이프는 부르는 쪽이 한다.
(function () {
  const A = window.AGENTDM || {}, T = A.strings || {};
  const locale = A.locale || A.lang || 'en';
  window.t = (key, ...args) => { let n = 0; return (T[key] || key).replace(/%(?:(\d+)\$)?@/g, (_, i) => args[i ? i - 1 : n++]); };
  const fmt = o => { try { return new Intl.DateTimeFormat(locale, o); } catch { return new Intl.DateTimeFormat('en', o); } };
  window.DATE = {md: fmt({month: 'numeric', day: 'numeric'}), hm: fmt({hour: 'numeric', minute: '2-digit'}), wd: fmt({month: 'numeric', day: 'numeric', weekday: 'short'})};
  document.documentElement.lang = A.lang || 'en';
  if (!Object.keys(T).length) return;
  // 이미 있는 마크업: 글자 노드와 title · aria-label · placeholder 를 바꾼다.
  const swap = s => { const k = s.trim(); return T[k] ? s.replace(k, () => T[k]) : s; };
  const w = document.createTreeWalker(document.documentElement, NodeFilter.SHOW_TEXT);
  while (w.nextNode()) { const p = w.currentNode.parentElement; if (p && !/^(SCRIPT|STYLE)$/.test(p.tagName)) w.currentNode.data = swap(w.currentNode.data); }
  for (const a of ['title', 'aria-label', 'placeholder']) document.querySelectorAll(`[${a}]`).forEach(e => e.setAttribute(a, swap(e.getAttribute(a))));
})();
