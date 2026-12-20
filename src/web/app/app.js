"use strict";
/* Basket Odds: the screens Sam works in, on the live API.
   The password stays in this page only, in memory, and goes to the API on every request (HTTP Basic).
   Every number comes from the API; the page only lays it out. Writes go to the API and the data is read again. */
const API = "/api/basketodds/v1";
let AUTH = "", ME = null, APP = null;
const KEEP = { page: null, tab: {}, sim: null, cache: { byDay: {}, lot: {}, goal: {} } };

class Fail extends Error { constructor(status, message) { super(message); this.status = status; } }
async function call(path, body) {
  const init = { headers: { Authorization: AUTH, Accept: "application/json" }, credentials: "omit", cache: "no-store" };
  if (body !== undefined) { init.method = "POST"; init.headers["Content-Type"] = "application/json"; init.body = JSON.stringify(body); }
  const r = await fetch(API + path, init);
  let j = null;
  try { j = await r.json(); } catch (e) { j = null; }
  if (!r.ok) throw new Fail(r.status, (j && j.error && j.error.message) || (r.status === 401 ? "User or password not accepted" : path + " answered " + r.status));
  if (body !== undefined && path === "/actions" && j && j.uid) mineAdd(j.uid);
  // A choice on an SCO issue names in its answer the decisions it recorded.
  if (body !== undefined && path.endsWith("/choose") && j) new Set(JSON.stringify(j).match(/BO-[A-Z]+-\d{5,}/g) || []).forEach(mineAdd);
  return j;
}
/* The decisions made in this browser: the demo user is shared, so a tick that is not in this
   list was made by someone else on the same demo. */
function mineGet() { try { return JSON.parse(sessionStorage.getItem("bo.mine") || "[]"); } catch (e) { return []; } }
function mineAdd(uid) { try { const m = mineGet(); m.push(uid); sessionStorage.setItem("bo.mine", JSON.stringify(m.slice(-200))); } catch (e) { /* private mode */ } }

/* The status first, then the rest at once. The web requests share the license units of one user, so the
   community edition takes three people loading at the same time (27 requests) without a refusal. */
async function loadAll(say) {
  const st = await call("/status");
  if (!st.ready) throw new Fail(503, "The first daily run has not finished yet. Try again in a minute.");
  // All at once: they read only and do not depend on each other, so the wait is the slowest one
  // (the board), not the sum of nine round trips.
  say("Simulating every open order");
  const [board, reach, actions, promised, shelf, buy, backtest, health] = await Promise.all(
    ["/board", "/reach", "/actions", "/orders", "/shelf", "/buy", "/backtest", "/health"].map(p => call(p)));
  return build({ st, board, reach, actions, promised, shelf, buy, backtest, health });
}

function build(a) {
  const { board, shelf, buy } = a;
  const parts = {};
  board.parts.forEach(p => { parts[p.id] = p.name; });
  [...shelf.byItem, ...buy.buy, ...buy.reduce, ...shelf.useBeforeExpiry, ...shelf.discardNow].forEach(r => { if (r.itemName) parts[r.item] = r.itemName; });
  const weeks = {};
  board.plan.forEach(w => {
    const d = new Date(w.week + "T12:00:00"); d.setDate(d.getDate() - ((d.getDay() + 6) % 7));
    const monday = d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
    const k = weeks[monday] || (weeks[monday] = { week: monday, planned: 0, onTime: 0, late: 0, never: 0 });
    ["planned", "onTime", "late", "never"].forEach(f => { k[f] += w[f]; });
  });
  const units = { expired: 0, under21: 0, usable: 0 };
  shelf.byItem.forEach(i => { units.expired += i.expiredUnits; units.under21 += i.under21Units; units.usable += i.usableUnits; });
  const decided = a.actions.decided.slice().sort((x, y) => (x.decidedAt < y.decidedAt ? 1 : -1));
  return {
    asOf: board.asOf, horizon: buy.horizon, run: board.run, summary: board.summary, orders: board.orders, plan: board.plan,
    weeks: Object.values(weeks).sort((x, y) => (x.week < y.week ? -1 : 1)),
    products: Object.fromEntries(board.products.map(p => [p.id, p.name])),
    suppliers: Object.fromEntries(board.suppliers.map(s => [s.id, s.name])),
    parts, buy, suggestions: a.actions.suggestions, decided, shelf, shelfUnits: units,
    spells: board.spells, promised: a.promised.orders, stores: a.promised.stores, promiseRule: a.promised.rule,
    backtest: a.backtest, health: a.health, reach: a.reach, more: board,
  };
}

/* ---------- sign in, load, reload ---------- */
const $id = id => document.getElementById(id);
function loadingScreen(t) { $id("main").innerHTML = `<div class="loading" aria-live="polite"><b>Reading the latest run</b><span id="ldmsg">${t}</span></div>`; }
/* While a write reloads the data, the screen takes no clicks: they would act on the old state. */
const busyApp = on => document.body.classList.toggle("busyapp", !!on);
async function refresh(after) {
  try {
    const D = await loadAll(t => { const e = $id("ldmsg"); if (e) e.textContent = t; });
    busyApp(false);
    APP = startApp(D, ME);
    if (after) after(APP);
  } catch (e) {
    busyApp(false);
    if (e.status === 401) return signOut("Signed out: the API no longer accepts this user.");
    $id("main").innerHTML = `<div class="loading"><b>Could not read the data</b><span>${String(e.message).replace(/[<>&]/g, "")}</span><p><button class="btn" id="retry">Try again</button></p></div>`;
    $id("retry").onclick = () => { loadingScreen("Trying again"); refresh(after); };
  }
}
function signOut(msg) {
  AUTH = ""; ME = null; APP = null;
  $id("app").hidden = true; $id("bottom").hidden = true; $id("gate").hidden = false;
  $id("password").value = "";
  const m = $id("message"); m.hidden = !msg; m.textContent = msg || "";
}
$id("signin").addEventListener("submit", async e => {
  e.preventDefault();
  const user = $id("user").value.trim(), pw = $id("password").value, m = $id("message"), b = $id("go");
  AUTH = "Basic " + btoa(unescape(encodeURIComponent(user + ":" + pw)));
  b.disabled = true; m.hidden = true;
  try {
    ME = await call("/me");
    $id("password").value = "";
    $id("gate").hidden = true; $id("app").hidden = false; $id("bottom").hidden = false;
    $id("uname").textContent = ME.user;
    $id("avatar").textContent = ME.user.slice(0, 2).toUpperCase();
    $id("urole").textContent = ME.canApprove ? "Warehouse manager, approves" : "Viewer, reads only";
    loadingScreen("Checking the API");
    refresh();
  } catch (err) {
    AUTH = "";
    m.textContent = err.status === 401 ? "User or password not accepted." : err.message;
    m.hidden = false;
  } finally { b.disabled = false; }
});
/* The button waits for this script: a click before it loads would be a plain form post, which the page refuses. */
{ const go = $id("go"); go.disabled = false; go.textContent = "Sign in"; }

/* Demo accounts: the build writes demo.json when it creates the demo users. One click fills the form. */
fetch("demo.json", { cache: "no-store" }).then(r => r.ok ? r.json() : null).then(d => {
  if (!d || !d.password || !Array.isArray(d.users)) return;
  const box = $id("demoUsers");
  box.innerHTML = `<b>Demo accounts</b><span class="note">Click one to fill in the user and the password, then Sign in.</span><div class="acts">${d.users.map(u => `<button type="button" class="btn sm" data-demo="${String(u.user).replace(/[<>&"]/g, "")}">${String(u.user).replace(/[<>&"]/g, "")}${u.role ? " (" + String(u.role).replace(/[<>&"]/g, "") + ")" : ""}</button>`).join("")}</div>`;
  box.querySelectorAll("[data-demo]").forEach(b => b.onclick = () => { $id("user").value = b.dataset.demo; $id("password").value = d.password; $id("message").hidden = true; $id("go").focus(); });
  box.hidden = false;
}).catch(() => {});
$id("signout").onclick = () => signOut("");
$id("reload").onclick = () => { loadingScreen("Reading again"); refresh(); };
$id("theme").onclick = () => { const r = document.documentElement; r.dataset.theme = r.dataset.theme === "dark" ? "light" : "dark"; if (APP) APP.render(); };
if (matchMedia("(prefers-color-scheme: dark)").matches) document.documentElement.dataset.theme = "dark";
$id("scrim").onclick = () => APP && APP.closeDrawer();
addEventListener("keydown", e => { if (e.key !== "Escape") return; const x = document.getElementById("tbX"); if (x) x.click(); else if (APP) APP.closeDrawer(); });
addEventListener("hashchange", () => { if (APP) APP.hash(); });

function startApp(D, ME) {
const R = D.reach, M = D.more;

/* ---------- format ---------- */
const MON = ["Jan","Feb","Mar","Apr","May","Jun","Jul","Aug","Sep","Oct","Nov","Dec"], DOW = ["Sun","Mon","Tue","Wed","Thu","Fri","Sat"];
const dt = s => new Date(String(s).slice(0, 10) + "T12:00:00");
const fdm = s => MON[dt(s).getMonth()] + " " + dt(s).getDate();
/* The year shows when it is not the data's year: a lot "Dec 5" of next year must not read as expired. */
const fd = s => s ? fdm(s) + (String(s).slice(0, 4) !== String(D.asOf).slice(0, 4) ? ", " + String(s).slice(0, 4) : "") : "";
const fdy = s => s ? fdm(s) + ", " + dt(s).getFullYear() : "";
const fdw = s => DOW[dt(s).getDay()] + ", " + fd(s);
const fh = s => DOW[dt(s).getDay()] + " " + fd(s) + ", " + String(s).slice(11, 13) + ":00";
const n0 = v => Math.round(v).toLocaleString("en-US");
const n1 = v => (Math.round(v * 10) / 10).toLocaleString("en-US");
const usd = v => "$" + Math.round(v).toLocaleString("en-US");
const usdk = v => Math.abs(v) >= 1e6 ? "$" + (v / 1e6).toFixed(2) + "M" : Math.abs(v) >= 1e4 ? "$" + (v / 1e3).toFixed(1) + "k" : usd(v);
const pct = v => Math.round(v * 100) + "%";
const days = (a, b) => Math.round((dt(b) - dt(a)) / 864e5);
const addDays = (s, n) => { const d = dt(s); d.setDate(d.getDate() + n); return d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0"); };
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const part = id => D.parts[id] || id, sup = id => D.suppliers[id] || id, prod = id => D.products[id] || id;
/* The server stamps in UTC; every time on screen is the reader's own clock, one format everywhere. */
const stamp = s => { const d = new Date(String(s || "").slice(0, 19).replace(" ", "T") + "Z"); return isNaN(d) ? null : d; };
const p2 = n => String(n).padStart(2, "0");
const hm = s => { const d = stamp(s); return d ? p2(d.getHours()) + ":" + p2(d.getMinutes()) : ""; };
const locDay = d => d.getFullYear() + "-" + p2(d.getMonth() + 1) + "-" + p2(d.getDate());
const agoDay = s => { const d = stamp(s); if (!d) return ""; const n = days(locDay(d), locDay(new Date())); return n <= 0 ? "" : n === 1 ? "yesterday" : MON[d.getMonth()] + " " + d.getDate(); };
const when = s => [agoDay(s), hm(s)].filter(Boolean).join(" ");
/* The account that starts the demo day over is not a person: say what it did. */
const who = u => /^(irisowner|_system|superuser)$/i.test(u || "") ? "the demo reset" : u;
const whenAt = s => agoDay(s) ? agoDay(s) + " at " + hm(s) : "at " + hm(s);
const locStamp = s => { const d = stamp(s); return d ? locDay(d) + " " + hm(s) : String(s || "").slice(0, 16); };
/* A picture full size over the page; a click or Escape closes it. */
function zoomImg(src, alt) {
  const z = document.createElement("div"); z.className = "zoom"; z.setAttribute("role", "dialog"); z.setAttribute("aria-label", alt);
  z.innerHTML = `<img src="${esc(src)}" alt="${esc(alt)}"><span>Click anywhere or press Esc to close</span>`;
  const close = () => { z.remove(); removeEventListener("keydown", key, true); }, key = e => { if (e.key === "Escape") { e.stopPropagation(); close(); } };
  z.onclick = close; addEventListener("keydown", key, true); document.body.appendChild(z);
}
const nowHM = () => { const d = new Date(); return String(d.getHours()).padStart(2, "0") + ":" + String(d.getMinutes()).padStart(2, "0"); };
const AS = D.asOf, S = D.summary, C = D.buy.check, MIN21 = addDays(D.asOf, 21);
const ZONES = Object.fromEntries(M.zones.map(z => [z.code, z]));
const zname = c => (ZONES[c] ? ZONES[c].name : c);
const ZCOL = { DOCK: "var(--s2)", PERIM: "var(--s1)", CORE: "var(--s3)" };
const ZSHORT = { DOCK: "Dock", PERIM: "Perimeter", CORE: "Core" };
const fixText = t => String(t || "").replace(/PART\d+/g, m => part(m)).replace(/SUP-\d+/g, m => sup(m)).replace(/(\d{4}-\d{2}-\d{2})/g, m => fd(m));
const toast = (t, act) => { const e = document.getElementById("toast"); e.textContent = t; if (act) { const b = document.createElement("button"); b.className = "tundo"; b.textContent = act[0]; b.onclick = () => { e.style.display = "none"; act[1](); }; e.appendChild(b); } e.style.display = "block"; clearTimeout(e._t); e._t = setTimeout(() => e.style.display = "none", act ? 7000 : 2800); };
const sum = (a, f) => a.reduce((s, x) => s + (f ? f(x) : x), 0);
/* Average value of a basket in the open store orders, the same as the SCO issue analysis uses: baskets to dollars. */
const BASKET_USD = (u => u ? Math.round(sum(M.revenue, r => r.open) / u * 100) / 100 : 0)(sum(M.revenue, r => r.openUnits || 0));
const basketUsd = n => BASKET_USD && Math.round(n) > 0 ? usdk(Math.round(n) * BASKET_USD) : "";

/* ---------- icons ---------- */
const STI = {
  crit: '<svg viewBox="0 0 16 16"><path d="M5 1h6l4 4v6l-4 4H5l-4-4V5z"/><path d="M7.2 4h1.6v5H7.2zM7.2 10.5h1.6v1.6H7.2z" fill="#fff"/></svg>',
  serious: '<svg viewBox="0 0 16 16"><path d="M8 1l7.5 13h-15z"/><path d="M7.2 5.5h1.6v4.5H7.2zM7.2 11h1.6v1.5H7.2z" fill="#fff"/></svg>',
  warn: '<svg viewBox="0 0 16 16"><path d="M8 1l7.5 13h-15z"/><path d="M7.2 5.5h1.6v4.5H7.2zM7.2 11h1.6v1.5H7.2z" fill="#0b0b0b"/></svg>',
  good: '<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="7.5"/><path d="M4.5 8.2l2.3 2.3 4.7-4.8" stroke="#fff" stroke-width="1.8" fill="none"/></svg>',
  info: '<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="7.5"/><path d="M7.2 7h1.6v5H7.2zM7.2 4h1.6v1.6H7.2z" fill="#fff"/></svg>',
  brand: '<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="7.5"/><path d="M7.2 7h1.6v5H7.2zM7.2 4h1.6v1.6H7.2z" fill="#fff"/></svg>',
};
const chip = (k, t, big) => `<span class="chip ${k}${big ? " big" : ""}">${STI[k]}${esc(t)}</span>`;
const IC = {
  hist: '<circle cx="12" cy="12" r="8"/><path d="M12 8v4l3 2"/>',
  print: '<path d="M7 9V3h10v6M7 17H4v-7h16v7h-3"/><path d="M7 14h10v7H7z"/>',
  today: '<path d="M3 5h18M3 12h18M3 19h12"/>',
  sim: '<path d="M4 19l5-6 4 3 7-9"/><path d="M15 7h5v5"/>',
  orders: '<path d="M4 4h16v16H4zM8 9h8M8 13h8M8 17h5"/>',
  buy: '<path d="M3 4h2l2.4 11h11L21 7H6.2"/><circle cx="9" cy="20" r="1.4"/><circle cx="17" cy="20" r="1.4"/>',
  truck: '<path d="M2 6h11v10H2zM13 10h4l3 3v3h-7z"/><circle cx="6" cy="18" r="1.8"/><circle cx="17" cy="18" r="1.8"/>',
  shelf: '<path d="M12 3v4M5 7h14l-1 13H6zM9 12h6"/>',
  humidity: '<path d="M12 3s6 6.5 6 11a6 6 0 0 1-12 0c0-4.5 6-11 6-11z"/>',
  trust: '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="4"/><circle cx="12" cy="12" r=".8"/>',
  history: '<circle cx="12" cy="12" r="8.5"/><path d="M12 7.5V12l3 2"/>',
  goals: '<circle cx="12" cy="12" r="8"/><circle cx="12" cy="12" r="4"/>',
  rush: '<path d="M3 12h10M9 7l5 5-5 5M17 5v14"/>',
  trash: '<path d="M4 7h16M9 7V4h6v3M6 7l1 13h10l1-13"/>',
  cut: '<circle cx="6" cy="7" r="2.5"/><circle cx="6" cy="17" r="2.5"/><path d="M8 8.5L20 18M8 15.5L20 6"/>',
  bot: '<rect x="5" y="8" width="14" height="11" rx="3"/><path d="M12 4v4M9 13h.01M15 13h.01"/>',
};
const icon = (k, cls) => `<span class="ico ${cls}"><svg viewBox="0 0 24 24">${IC[k]}</svg></span>`;
const INFO = '<svg viewBox="0 0 16 16"><circle cx="8" cy="8" r="7.5"/><path d="M7.2 7h1.6v5H7.2zM7.2 4h1.6v1.6H7.2z" fill="#fff"/></svg>';
const explain = h => `<div class="explain">${INFO}<div>${h}</div></div>`;

/* ---------- tooltip ---------- */
const tip = document.getElementById("tip");
const showTip = (e, h) => { tip.innerHTML = h; tip.style.display = "block"; const w = tip.offsetWidth, hh = tip.offsetHeight; let x = e.clientX + 14, y = e.clientY + 14; if (x + w > innerWidth - 8) x = e.clientX - w - 14; if (y + hh > innerHeight - 8) y = e.clientY - hh - 14; tip.style.left = x + "px"; tip.style.top = y + "px"; };
const hideTip = () => { tip.style.display = "none"; };
const bindTips = root => root.querySelectorAll("[data-tip]").forEach(n => { n.onmousemove = e => showTip(e, n.dataset.tip); n.onmouseleave = hideTip; });

/* ---------- simulator: the engine's futures, read back ---------- */
const BASKETS = Object.keys(R.products).sort((a, b) => prod(a) < prod(b) ? -1 : 1);
const dayIx = s => Math.max(0, Math.min(R.days.length - 1, R.days.indexOf(s) >= 0 ? R.days.indexOf(s) : days(R.asOf, s)));
function chanceOf(product, qty, day) {
  const k = R.products[product].kits[dayIx(day)];
  if (qty <= 0) return 1;
  const j = k.findIndex(v => v >= qty);
  if (j < 0) return 0;
  if (j === 0) return 1;
  const f = (qty - k[j - 1]) / Math.max(1e-9, k[j] - k[j - 1]);
  return Math.max(0, Math.min(1, 1 - (R.steps[j - 1] + f * (R.steps[j] - R.steps[j - 1]))));
}
function safeMax(product, day) {
  let lo = 0, hi = R.products[product].kits[dayIx(day)][20];
  while (lo < hi) { const mid = Math.ceil((lo + hi) / 2); if (chanceOf(product, mid, day) >= 0.9) lo = mid; else hi = mid - 1; }
  return lo;
}
function simulate(product, qty, day) {
  const i = dayIx(day), k = R.products[product].kits[i];
  const chance = chanceOf(product, qty, day), sure = safeMax(product, day), typical = k[10];
  const first = from => { for (let j = from; j < R.days.length; j++) if (R.products[product].kits[j][2] >= qty) return R.days[j]; return null; };
  const parts = R.products[product].recipe.map(([pt, per]) => {
    const have = R.parts[pt].p10[i], need = qty * per, short = Math.max(0, need - have);
    const f = R.parts[pt], best = f.fastestSupplier ? { s: f.fastestSupplier, lead: f.leadDaysP90, by: addDays(day, -f.leadDaysP90) } : null;
    return { pt, per, need, have, short, best };
  }).sort((a, b) => b.short - a.short);
  const verdict = chance >= 0.9 ? ["good", "Yes, you can count on it"] : chance >= 0.5 ? ["warn", "Risky"] : ["crit", "Not with what is coming"];
  return { chance, sure, typical, earliest: first(0), later: first(i), parts, verdict, short: parts.filter(p => p.short > 0) };
}
function todoText(r) {
  if (r.chance >= 0.9) return "Nothing: it is on track.";
  const p = r.short[0]; if (!p) return "No single part is short; the parts arrive too late. Pick a later day.";
  return p.best && days(AS, p.best.by) >= 0 ? `Order about ${n0(p.short)} more ${part(p.pt)} from ${sup(p.best.s)} by ${fd(p.best.by)}.` : p.best ? `${part(p.pt)} is short and no order can arrive in time: promise fewer or pick a later day.` : `Find more ${part(p.pt)}: no supplier on record.`;
}

/* ---------- state: what the API says was decided ---------- */
const KIND = { buy: "Purchase", reduce: "Reduce", expedite: "Deliver sooner", discard: "Write-off", humidity: "Humidity", chase: "Call", task: "Today's list", order: "Promise" };
const KEYOF = { buy: "buy:", humidity: "hum:", expedite: "exp:", discard: "dis:", reduce: "red:" };
const LIVE = ["approved", "ordered", "arrived", "done", "rejected"];
const decisions = {};
const STORE = Object.fromEntries(D.stores.map(c => [c.id, c.name]));
const store = id => STORE[id] || id;
D.decided.forEach(a => {
  // A rush is stored as po|line or so|line; the suggestion names only the line.
  const k = (KEYOF[a.kind] || a.kind + ":") + (a.kind === "expedite" ? a.ref.replace(/^[a-z]+\|/, "") : a.ref);
  if (decisions[k] || !LIVE.includes(a.status)) return;
  decisions[k] = { status: a.status, note: a.note, uid: a.uid, at: hm(a.decidedAt), ago: agoDay(a.decidedAt), by: a.decidedBy, a };
});
/* SCO's issue analyses: the options it waits for, or what was chosen. By issue, from GET /board. */
const OFFERS = M.offers || {};
const lateOffer = ref => "BO-LATE-" + ref;
const chosenOn = uid => { const c = (OFFERS[uid] || {}).chosen; return c ? { status: "chosen", note: String(c.result || "").replace(/\d{4}-\d\d-\d\d/g, fd), uid, at: hm(c.at), ago: agoDay(c.at), by: c.by, name: c.name } : null; };
const groupDecided = refs => refs.length && refs.every(r => decisions[r]) ? decisions[refs[0]] : null;
/* An approved purchase whose purchase order this app already placed in SCO. */
const inSco = a => a.kind === "buy" && a.status === "approved" && !!a.purchaseOrderLine;
const tracked = D.decided.filter(a => a.kind === "buy" && ["approved", "ordered", "arrived", "done"].includes(a.status));
const whatOf = a => a.kind === "discard" ? `Write off ${n0(a.units)} ${part(a.item)}` : a.kind === "buy" ? `Order ${n0(a.units)} ${part(a.item)} from ${sup(a.supplier)}` : a.kind === "reduce" ? `Reduce ${part(a.item)} with ${sup(a.supplier)} to ${n0(a.keep)} units` : a.kind === "expedite" ? `Ask ${sup(a.supplier)} to deliver ${n0(a.units)} ${part(a.item)} sooner` : a.kind === "chase" ? `Called ${sup(a.supplier)} about ${(SHIP[a.ref] && shipPOs(SHIP[a.ref])) || "delivery " + String(a.ref || "").slice(0, 8)}${a.arriveBy ? ": new ETA " + fd(a.arriveBy) : ""}` : a.kind === "humidity" && D.spells.some(x => x.uid === a.ref) ? humItem(D.spells.find(x => x.uid === a.ref)).title : `${KIND[a.kind] || a.kind}: ${fixText(a.effect)}`;
const promised = D.promised.filter(o => R.products[o.product]);
const sim = KEEP.sim || (KEEP.sim = { customer: D.stores.length ? D.stores[0].id : "", product: "PROD003", qty: 1500, by: addDays(D.asOf, 12) });
if (!STORE[sim.customer] && D.stores.length) sim.customer = D.stores[0].id;
if (!R.products[sim.product]) sim.product = BASKETS[0];
if (sim.by < R.asOf || sim.by > R.horizon) sim.by = addDays(R.asOf, 12);
const CAN = !!ME.canApprove;
/* Start the demo day over: every decision that can be undone is undone, for everyone. */
$id("resetday").onclick = async () => {
  if (!CAN) return toast("Signed in as a viewer: reading only.");
  if (!confirm("Start the demo day over? Every tick, call and decision that can be undone is undone, and every promised order is cancelled, for everyone. History keeps both.")) return;
  busyApp(true);
  try { const r = await call("/demo/reset", { note: "Demo day started over" }); refresh(() => toast(`Day started over: ${r.undone} undone${r.promisesCancelled ? `, ${r.promisesCancelled} promised order${r.promisesCancelled === 1 ? "" : "s"} cancelled` : ""}${r.kept.length ? `, ${r.kept.length} kept (SCO already acted on them)` : ""}.`)); }
  catch (e) { busyApp(false); toast(e.message); }
};
$id("tourlink").onclick = () => tourAgain();
const DIS = CAN ? "" : ' disabled title="Signed in as a viewer: reading only"';
const RUNAT = hm(D.run.startedAt) || "06:00";
const ISSUE = Object.fromEntries(M.issues.map(i => [i.uid, i]));
/* The identifiers Sam needs to act on a suggestion: the purchase order and line, the day
   the supplier committed to, the lot and where it sits. All from GET /board. */
/* An order placed by this app has the decision's uid, shown whole. */
const short = id => /^BO-BUY-/.test(id || "") ? String(id).replace(/-10$/, "") : String(id || "").slice(0, 8);
const lineNo = line => String(line || "").split("-").pop();
const poRef = (po, line) => po ? `PO ${short(po)}${line ? " line " + lineNo(line) : ""}` : "";
const POL = Object.fromEntries(M.openPurchases.map(p => [p.line, p]));
const INB = M.inbound || [];
const SHIP = Object.fromEntries(INB.map(x => [x.shipment, x]));
const SHIP_OF_LINE = {}; INB.forEach(x => x.lines.forEach(l => { if (l.line) SHIP_OF_LINE[l.line] = x; }));
const LOT = Object.fromEntries(M.lots.map(l => [l.lot, l]));
const CAT = Object.fromEntries(M.parts.map(p => [p.id, p.category || ""]));
const lotZone = id => { const l = LOT[id]; return l && l.zone ? ZSHORT[l.zone] || l.zone : "Not placed"; };
const assumed = slot => !slot || /^default/.test(slot);
/* A rush: what is already bought, where it is now and the day it was promised. */
function rushFacts(x) {
  if (x.kind === "transit") {
    const sh = SHIP[x.ref], l = sh && (sh.lines.find(y => y.item === x.item) || sh.lines[0]);
    return { po: l && l.po, line: l && l.line, onTruck: true, committed: sh && sh.committed, eta: sh && sh.eta, daysLate: sh ? sh.daysLate : 0, due: sh && (sh.committed || sh.eta) };
  }
  const p = POL[x.ref], sh = SHIP_OF_LINE[x.ref];
  return { po: p ? p.po : String(x.ref).replace(/-\d+$/, ""), line: x.ref, onTruck: !!sh, committed: sh && sh.committed, eta: sh && sh.eta, daysLate: sh ? sh.daysLate : 0, due: (sh && sh.committed) || x.plannedDay };
}
/* Friday's list covers the weekend: humidity up to the end of the next working day. */
const NEXTWORK = addDays(AS, ({ 5: 3, 6: 2 })[dt(AS).getDay()] || 1);
/* Days late counted to the day on screen, the same number on every page (late = past the committed day on the data day). */
INB.forEach(x => { const c = x.committed && String(x.committed).slice(0, 10); if (c) x.daysLate = c < NEXTWORK ? days(c, NEXTWORK) : 0; });
/* A lot that expires by the day on screen goes to the write-off, not to a humid zone's list. */
D.spells.forEach(sp => {
  if (!sp.exposedLots || !sp.exposedLots.length) return;
  const keep = sp.exposedLots.filter(l => !l.expires || String(l.expires).slice(0, 10) > NEXTWORK);
  /* One lot count on every screen: the zone's list, the Humidity table and the drawer. */
  sp.toPull = sp.exposedLots.length - keep.length; sp.exposedLots = keep; sp.lots = keep.length; sp.units = sum(keep, l => l.units);
});
const pullTxt = s => s.toPull ? `; ${s.toPull} more expire by ${DOW[dt(NEXTWORK).getDay()]}, on the write-off list` : "";
const lateTxt = x => `${x.daysLate} ${x.daysLate === 1 ? "day" : "days"} late by ${DOW[dt(NEXTWORK).getDay()]}`;
/* Writes: the API decides, then every screen reads the new state. */
async function post(path, body, done) {
  try {
    const r = await call(path, body);
    // Walking the day's list, the drawer waits where it is and the next line takes its place.
    if (KEEP.walk) drawer.dataset.stale = "1"; else closeDrawer();
    busyApp(true);
    await refresh(app => { if (done) done(app, r); if (KEEP.walk && drawer.dataset.stale) app.walkOn(); });
    return r;
  } catch (e) {
    if (e.status === 401) { signOut("Signed out: the API no longer accepts this user."); return null; }
    // 409: someone (another tab, another voter) already changed it. Read the data again, so the
    // screen shows what is saved now instead of the old state.
    if (e.status === 409) { leaveDrawer(); busyApp(true); toast("Already changed in the meantime: " + e.message + " The screen now shows what is saved."); await refresh(); return null; }
    // A refused write leaves the drawer as it was, with the reason.
    drawer.classList.remove("busy"); drawer.querySelectorAll(".dbusy").forEach(x => x.remove());
    drawer.querySelectorAll(".df .btn").forEach(x => { x.disabled = !CAN && x.matches("[title]"); });
    toast(e.message);
    return null;
  }
}

/* ---------- the decisions of the day ---------- */
const buyKey = b => "buy:" + b.item + "|" + b.purchase;
/* The decisions of the day, in the order of the contest's three problems: late suppliers
   (with the purchases and cuts), expiring stock, humidity; then promised orders at risk.
   Each one carries what Sam needs to act on it: purchase order and line, lot and zone. */
function humItem(s) {
  const exp = s.exposedLots || [], n = exp.length || s.lots, units = exp.length ? sum(exp, l => l.units) : s.units;
  const move = s.riskLevel === "Critical" && s.zoneCode !== "CORE" && /^Move /.test(s.action), dry = s.riskLevel === "Critical" && !move;
  const zone = ZSHORT[s.zoneCode].toLowerCase(), when = days(AS, s.startHour) <= 0 ? "now" : "from " + fh(s.startHour);
  return {
    key: "hum:" + s.uid, group: "hum", offer: s.uid, posts: [{ kind: "humidity", ref: s.uid }], done: decisions["hum:" + s.uid], kind: "humidity", icon: "humidity", tone: s.riskLevel === "Critical" ? "crit" : "warn",
    title: move ? `Move ${n} lots from the ${zone} to the core racks` : dry ? `Dry the ${zone}: dehumidifier on, doors closed` : `Check ${n} lots in the ${zone}`,
    sub: `${s.categories}, humidity up to ${s.peakHumidity}% ${when}${move ? `; the core racks stay dry enough for ${s.categories.toLowerCase()}` : dry ? (s.zoneCode === "CORE" ? "" : "; moving them would not help, the core racks get too humid for them as well") : `, under the ${s.criticalAbove}% action limit`}`,
    skip: `${n0(units)} units sit at up to ${s.peakHumidity}%, against a ${s.criticalAbove}% limit for ${s.limitCategory.toLowerCase()}.`,
    impact: n0(units), impactL: "units exposed", due: days(AS, s.startHour) <= 0 ? "Now" : fdw(s.startHour), noteNeeded: true, okLabel: move ? "Mark moved" : "Mark checked", safe: false,
    stats: [["Peak humidity", s.peakHumidity + "%", fh(s.peakHour)], ["Window", s.hours + " h above " + s.warnAbove + "%", fh(s.startHour) + " to " + fh(s.endHour)], ["Lots", n, n0(units) + " units" + pullTxt(s)], ["Limits", s.warnAbove + "% / " + s.criticalAbove + "%", "watch / act, " + s.limitCategory.toLowerCase()]],
    lots: exp, lotsMove: move,
    why: [s.action, s.verification, move ? "Marking it moved records these lots in the core racks, so the next run no longer counts them here." : "", `SCO issue ${s.uid}: it closes with your note.`, "Hourly forecast for the warehouse, estimated per zone: the dock opens for every truck, the core is far from the doors."],
  };
}
function rushItem(x) {
  const f = rushFacts(x), ref = poRef(f.po, f.line);
  const where = f.onTruck ? (f.daysLate > 0 ? `on a truck, committed ${fd(f.committed)}, ${f.daysLate} ${f.daysLate === 1 ? "day" : "days"} late by ${DOW[dt(NEXTWORK).getDay()]}` : `on a truck, committed for ${fd(f.committed)}`) : `not shipped yet, due to ship ${fd(f.due)}`;
  return {
    key: "exp:" + x.ref, group: "sup", offer: lateOffer(x.ref), posts: [{ kind: "expedite", ref: x.ref }], done: decisions["exp:" + x.ref] || chosenOn(lateOffer(x.ref)), kind: "expedite", icon: "rush", tone: f.daysLate > 0 ? "serious" : "warn", safe: true,
    // Not late yet: the ask is to hold the date on the order, which the simulations expect it to miss.
    title: f.daysLate > 0 ? `Ask ${sup(x.supplier)} to deliver ${n0(x.units)} ${part(x.item)} sooner` : `Make sure ${sup(x.supplier)} ${f.onTruck ? "delivers" : "ships"} ${n0(x.units)} ${part(x.item)} by ${fd(f.onTruck ? f.committed : f.due)} (expected late)`,
    sub: `${ref}, ${where}. Why: on time, it puts ${n0(x.gainBaskets)} more baskets out on their day${basketUsd(x.gainBaskets) ? `, about ${basketUsd(x.gainBaskets)} of store orders` : ""}, at no extra cost (the line is already bought)`,
    skip: `${n0(x.lateBaskets)} baskets ship late waiting for it, instead of ${n0(Math.max(0, Math.round(x.lateBaskets) - Math.round(x.gainBaskets)))} if it comes on its day.`,
    impact: "+" + n0(x.gainBaskets), impactL: "baskets on time" + (basketUsd(x.gainBaskets) ? ", " + basketUsd(x.gainBaskets) : ""), due: "this week", okLabel: "Approve",
    stats: [["Gain", "+" + n0(x.gainBaskets), "baskets on time"], ["Units", n0(x.units), part(x.item)], ["Purchase order", ref || "-", sup(x.supplier)], [f.onTruck ? "Committed" : "Ships", f.due ? fd(f.due) : "-", f.onTruck ? (f.eta ? "expected " + fd(f.eta) : "on a truck") : "the ship date on the order"]],
    why: [`Call ${sup(x.supplier)} about ${ref} and ask for ${f.onTruck ? (f.daysLate > 0 ? `delivery on ${fd(NEXTWORK)}, the first working day: it was committed for ${fd(f.committed)}` : `delivery by ${fd(f.committed)}, the day they committed to, or earlier`) : `it to ship by ${fd(f.due)}, the ship date on the order, or earlier`}. The simulations draw the delivery times of ${sup(x.supplier)} from its history, which can run past the date on the order; "sooner" means sooner than that.`, "The same simulations run twice: as things are, and with this line arriving on its promised day. The gain is the difference.", "It costs nothing extra: the line is already bought.", BASKET_USD ? `Dollars: baskets times $${BASKET_USD.toFixed(2)}, the average basket in the open store orders (the SCO issue analysis uses the same).` : "", "Lines with a gain under 10 baskets stay in Purchases."],
  };
}
function items() {
  const out = [];
  D.buy.buy.filter(b => days(AS, b.orderBy) <= 2).forEach(b => out.push(buyItem(b)));
  D.suggestions.expedite.filter(x => x.gainBaskets >= 10).forEach(x => out.push(rushItem(x)));
  const redAll = D.buy.reduce.filter(r => days(AS, r.requestedShip) <= 7), redOpen = redAll.filter(r => !decisions["red:" + r.purchaseOrderLine]), red = redOpen.length ? redOpen : redAll;
  if (red.length) out.push({
    key: "reduce:week", group: "sup", posts: redOpen.map(r => ({ kind: "reduce", ref: r.purchaseOrderLine })), done: redOpen.length ? null : decisions["red:" + redAll[0].purchaseOrderLine], kind: "reduce", icon: "cut", tone: "warn", safe: false,
    title: `Reduce ${red.length} purchase lines before they ship`, sub: `${n0(sum(red, r => r.reduceBy))} units would expire before any basket uses them`,
    skip: `${usdk(sum(red, r => r.value))} is spent on stock that expires unused.`,
    impact: usdk(sum(red, r => r.value)), impactL: "not spent", due: "this week", okLabel: "Approve all",
    table: { head: ["Purchase order", "Item", "Supplier", "Ships", "Reduce by", "Keep"], rows: red.map(r => [poRef((POL[r.purchaseOrderLine] || {}).po || String(r.purchaseOrderLine).replace(/-\d+$/, ""), r.purchaseOrderLine), part(r.item), sup(r.supplier), fd(r.requestedShip), n0(r.reduceBy), n0(r.keep)]) },
    why: ["Call each supplier with the purchase order and line above and lower the quantity to Keep.", "Each line keeps what baskets still need with 90% chance; only the rest is reduced.", `All ${D.buy.reduce.length} reductions together, in the simulations: ${usdk(C.now.expiredValue - C.withCuts.expiredValue)} less lost to expiry, baskets on time unchanged.`],
  });
  const disAll = D.shelf.discardNow, disOpen = disAll.filter(x => !decisions["dis:" + x.lot]), dis = disOpen.length ? disOpen : disAll;
  if (dis.length) out.push({
    key: "discard:all", group: "stock", posts: disOpen.map(x => ({ kind: "discard", ref: x.lot })), done: disOpen.length ? null : decisions["dis:" + disAll[0].lot], kind: "discard", icon: "trash", tone: "serious", safe: true,
    title: `Write off ${dis.length} expired lots`, sub: "SCO still counts them as stock you can ship",
    skip: `SCO keeps counting ${n0(sum(dis, x => x.units))} units that can never ship, and plans on them.`,
    impact: usdk(sum(dis, x => x.value)), impactL: n0(sum(dis, x => x.units)) + " units", due: "by 07:45", okLabel: "Approve",
    table: { head: ["Lot", "Item", "Units", "Expired", "Where"], rows: dis.map(x => [short(x.lot), part(x.item), n0(x.units), fd(x.expires), lotZone(x.lot)]) },
    why: ["Pull each lot by item and expiry date on the label; the lot code is the start of its SCO inventory id.", "Expired lots cannot ship. Basket Odds already leaves them out; the write-off fixes SCO too.", "Value at the average unit cost paid on purchase orders."],
  });
  humZoneItems().forEach(it => out.push(it));
  promised.filter(o => o.status === "atRisk").forEach(o => out.push({
    key: "ord:" + o.uid, group: "ord", kind: "order", icon: "goals", tone: "serious", promise: o,
    title: `Promised order at risk: ${n0(o.baskets)} ${prod(o.product)} for ${store(o.customer)}`, sub: `Ships ${fd(o.by)}. ${fixText(o.todo)}`,
    skip: `Its parts are ready by the day in ${pct(o.chance)} of the simulations, under 90%.`,
    impact: pct(o.chance), impactL: "chance" + (o.value ? ", " + usdk(o.value) + " order" : ""), due: fd(o.by), okLabel: null, safe: false,
  }));
  return out;
}
function buyItem(b) {
  const due = days(AS, b.orderBy);
  /* Several purchases of one item share one shortfall: each line says so, with the others. */
  const sib = D.buy.buy.filter(x => x.item === b.item && x.arriveBy === b.arriveBy && buyKey(x) !== buyKey(b));
  const per = (u => u.length ? sum(u) / u.length : 0)(Object.values(R.products).flatMap(p => p.recipe.filter(r => r[0] === b.item).map(r => r[1])));
  const need = sib.length ? `the order is split: ${n0(b.units)} here and ${sib.map(x => n0(x.units) + " from " + sup(x.supplier)).join(" and ")} cover the shortfall together; what is already on order does not cover it` : "what is already on order does not cover them";
  const lateN = INB.filter(x => x.supplier === b.supplier && x.daysLate > 0).length;
  const from = onOrAfter(b.neededFrom) > b.arriveBy ? onOrAfter(b.neededFrom) : b.arriveBy;
  return { key: buyKey(b), group: "sup", posts: [{ kind: "buy", ref: b.item + "|" + b.purchase }], done: decisions[buyKey(b)], kind: "buy", icon: "buy", tone: due <= 0 ? "crit" : due <= 2 ? "serious" : "info", buy: b, safe: false,
    title: `Order ${n0(b.units)} ${part(b.item)}`, sub: `From ${sup(b.supplier)}, arrives by ${fd(b.arriveBy)}. Why: baskets due from ${fd(onOrAfter(b.neededFrom))} need it; ${need}.`,
    skip: `Baskets that need ${part(b.item)} from ${fd(onOrAfter(b.neededFrom))} wait: what is already on order does not cover them.`,
    notice: b.orderBy <= NEXTWORK ? `Approving places the purchase order with ${sup(b.supplier)} in SCO now. Undo it in History while nothing has shipped.` : `Approving keeps the order for ${fd(b.orderBy)}: that morning Basket Odds places it with ${sup(b.supplier)} in SCO.`,
    impact: usd(b.value), impactL: "order value", due: b.orderBy <= NEXTWORK ? DOW[dt(NEXTWORK).getDay()] + " 10:00" : fd(b.orderBy), okLabel: b.orderBy <= NEXTWORK ? "Approve and order in SCO" : "Approve for " + fd(b.orderBy), rowLabel: "Approve",
    stats: [["Units", n0(b.units), `${n0(b.unitsTypical)} in a typical simulation`], ["Arrives by", fd(b.arriveBy), `${b.leadDaysP90} days, 9 in 10 deliveries`], ["Covers baskets due", fd(from) + " to " + fd(b.coversDueDatesTo), (from > onOrAfter(b.neededFrom) ? "due " + fd(onOrAfter(b.neededFrom)) + " to " + fd(addDays(from, -1)) + " ship once it arrives; " : "") + "then shelf life runs short"], ["Value", usd(b.value), "$" + b.unitCost.toFixed(2) + " a unit"]],
    why: [`${sup(b.supplier)} delivered this part in ${b.leadDaysP90} days or less 9 times in 10, so the order goes out ${due <= 0 ? "today" : "on " + fd(b.orderBy)}.`,
      lateN ? `${sup(b.supplier)} is late on ${lateN} ${lateN === 1 ? "delivery" : "deliveries"} now; the arrive-by date already counts its delays.` : "",
      b.unitsLate ? `${n0(b.unitsLate)} units${per ? `, about ${n0(b.unitsLate / per)} baskets,` : ""} are due before any order can arrive; those baskets ship late either way.` : "",
      // An alternative whose last order day is before the day on screen is no longer in time.
      (alt => alt ? `Other suppliers still in time, with the last day to order: ${fixText(alt)}.` : "")(String(b.alsoInTime || "").split("; ").filter(o => { const m = /by (\d{4}-\d\d-\d\d)/.exec(o); return o && (!m || m[1] >= NEXTWORK); }).map(o => o.replace(" by ", ", ")).join("; ")),
      b.capacityPerWeek ? `${sup(b.supplier)} has taken up to ${n0(b.capacityPerWeek)} of this part in a week, the most in its purchase history; above that the purchase is split with the next supplier in time.` : "",
      b.unitsBeyondCapacity ? `${n0(b.unitsBeyondCapacity)} more units are needed than any supplier in time has taken in a week: find another source.` : "", "Checked in the full simulation: none of these units expire before use.", "Once approved it counts as on the way, so it is never suggested twice."],
    chart: true };
}
const openItems = () => items().filter(i => !i.done);

/* ---------- drawer ---------- */
const wrap = document.getElementById("drawerWrap"), drawer = document.getElementById("drawer");
const closeDrawer = () => { wrap.classList.remove("open"); hideTip(); };
/* Closed by the person: the walk through the day's list stops there (Continue picks it up). */
const leaveDrawer = () => { KEEP.walk = null; closeDrawer(); };
function openDrawer(html, after) {
  const swap = wrap.classList.contains("open");
  drawer.classList.remove("busy", "swap"); delete drawer.dataset.stale; drawer.innerHTML = html; wrap.classList.add("open");
  if (swap) { void drawer.offsetWidth; drawer.classList.add("swap"); } drawer.querySelector(".x").onclick = leaveDrawer; drawer.querySelector(".db").scrollTop = 0; if (after) after(drawer); walkBar(); bindTips(drawer); }
const dhead = (chipHtml, title, sub) => `<div class="dh"><div class="top">${chipHtml}<button class="x" aria-label="Close">&times;</button></div><h2>${esc(title)}</h2>${sub ? `<p>${esc(sub)}</p>` : ""}</div>`;
const statsHtml = st => `<div class="stats">${st.map(s => `<div class="stat"><span>${esc(s[0])}</span><b>${esc(s[1])}</b><em>${esc(s[2])}</em></div>`).join("")}</div>`;
/* Columns of numbers (units, money, percent, gains) align right; names and dates stay left. */
const isNum = v => /^[-+$]?[\d,.]+(%| baskets| days late)?$/.test(String(v).trim()) || String(v).trim() === "-";
const tableHtml = t => { const num = t.head.map((h, i) => i > 0 && t.rows.length > 0 && t.rows.every(r => isNum(r[i]))); return `<div class="tw"><table><thead><tr>${t.head.map((h, i) => `<th${num[i] ? ' class="r"' : ""}>${esc(h)}</th>`).join("")}</tr></thead><tbody>${t.rows.map(r => `<tr>${r.map((c, i) => `<td${num[i] ? ' class="r tn"' : ""}>${esc(c)}</td>`).join("")}</tr>`).join("")}</tbody></table></div>`; };
/* Outside the day's list (Humidity, Purchases): the next open one of the same kind of decision. */
function nextOpen(key) { const L = items(), it = L.find(i => i.key === key); return it && L.find(i => i.group === it.group && i.key !== key && !i.done && i.kind !== "order"); }
/* ----- Walking the day's list: every line, whatever it opens, ends in the next one by the hour.
   KEEP.walk is the line being done (and, in the 10:00 line, which decision). */
let opening = false;
const decisionsOf = () => items().filter(i => i.group === "sup" || i.group === "ord");
function openLine(t) {
  if (t.appr && t.done) { KEEP.walk = null; return t.open(); }
  KEEP.walk = { key: t.key, time: t.time, item: null };
  opening = true;
  try { if (t.done && t.done.a && t.key !== "expired") actionDrawer(t.done.a); else t.open(); } finally { opening = false; }
}
/* Where the walk is. A line can change its key when its state changes (the expired lots after the
   write-off): then it is the one at the same hour. A call that is no longer the first one is done. */
function walkAt() {
  const w = KEEP.walk; if (!w || page !== "today") return null;
  const T = todayTasks(); let i = T.findIndex(t => t.key === w.key); const gone = i < 0;
  if (gone) i = T.findIndex(t => t.time === w.time && !t.hum);
  const line = T[i] || null, over = !line || (gone && /^(call|humz?):/.test(w.key));
  const item = line && line.appr && w.item ? decisionsOf().find(x => x.key === w.item) : null;
  return { T, i, line, item, done: over || !!(item ? item.done : line.done) };
}
/* What comes after: the next decision of the 10:00 line, the next open line by the hour, and
   after the last one the lines skipped before. */
function walkNext() {
  const c = walkAt(); if (!c) return null;
  const at = n => n && { label: n.title, go: () => openItem(n) };
  const L = c.item ? decisionsOf() : [], j = L.indexOf(L.find(x => c.item && x.key === c.item.key));
  const more = L.slice(j + 1).find(x => !x.done);
  if (more) return at(more);
  const n = c.T.slice(c.i + 1).concat(c.T.slice(0, Math.max(c.i, 0))).find(t => !t.done);
  if (n) return { label: n.time + " " + n.title, go: () => openLine(n) };
  return at(L.slice(0, Math.max(j, 0)).find(x => !x.done)) || null;
}
/* After something is saved: the same line while it has work left, or the next one. */
function walkOn() {
  const c = walkAt(); if (!c) return leaveDrawer();
  if (!c.done) {
    const r = c.line.rest && KEEP.walk.sup && c.line.rest.find(x => x.s.id === KEEP.walk.sup), x = r && r.late.find(l => !freshCall(l.lastCall));
    return x ? inboundDrawer(x) : openLine(c.line);
  }
  const n = walkNext(); if (n) return n.go();
  leaveDrawer(); toast("Every line of the day is done.");
}
/* The bar at the foot of every drawer opened from the list. */
function walkBar() {
  const c = walkAt(); if (!c) return;
  const n = walkNext(), back = !opening && c.line && !c.line.done && !c.line.appr && !c.line.hum && !/^call:/.test(c.line.key);
  let df = drawer.querySelector(".df"); if (!df) { drawer.insertAdjacentHTML("beforeend", `<div class="df"></div>`); df = drawer.querySelector(".df"); }
  const L = c.item ? decisionsOf() : [];
  df.insertAdjacentHTML("beforeend", `<div class="walk"><span class="tn">${c.i >= 0 ? `Line ${c.i + 1} of ${c.T.length}, ${c.T[c.i].time}${c.item ? `, decision ${L.findIndex(x => x.key === c.item.key) + 1} of ${L.length}` : ""}` : "Today's list"}</span>
    ${back ? `<button class="btn sm" id="wback">Back to the line</button>` : ""}${n ? `<button class="btn sm wnext${c.done ? " pri" : ""}" id="wnext" title="${esc(n.label)}">${c.done ? "Next" : "Skip to"}: ${esc(n.label)}</button>` : c.done ? `<button class="btn pri sm" id="wnext">Finish the day</button>` : `<span>The last open line</span>`}</div>`);
  const b = df.querySelector("#wback"), w = df.querySelector("#wnext");
  if (b) b.onclick = () => openLine(c.line);
  if (w) w.onclick = () => { if (n) return n.go(); leaveDrawer(); toast("Every line of the day is done."); };
}
/* The end of a button that saves: in the list, it also goes on. */
const andNext = () => !walkAt() ? "" : walkNext() ? " and next" : " and finish the day";
/* The lots a humid spell exposes, so whoever goes to the zone knows which ones. */
function lotsHtml(lots, move) {
  const guess = lots.some(l => assumed(l.slot));
  return `<div><h4>${move ? "Lots to move" : "Lots in the zone"} (${lots.length})</h4>${guess ? `<p class="note" style="margin:0 0 6px">SCO only knows the warehouse, not the rack. Where a lot sits comes from its category until a move is marked here. Find each lot by item and expiry date on the label.</p>` : ""}<div class="lotlist"><table><thead><tr><th>Lot</th><th>Item</th><th class="num">Units</th><th>Expires</th></tr></thead><tbody>${lots.map(l => `<tr><td title="${esc(l.lot)}"><code>${esc(l.lotNumber || l.lot.slice(0, 8))}</code></td><td>${esc(part(l.item))}<span class="note"> ${esc(l.category || "")}</span></td><td class="num">${n0(l.units)}</td><td>${fd(l.expires)}</td></tr>`).join("")}</tbody></table></div></div>`;
}
/* A late delivery whose gain is too small for Today: SCO still waits for a choice on it. */
function lateItem(uid) {
  const o = OFFERS[uid], i = ISSUE[uid] || {};
  return { key: "late:" + uid, group: "sup", offer: uid, posts: [], done: null, kind: "expedite", icon: "rush", tone: "warn", due: "this week",
    title: String(i.description || "").replace(/^Late supplier: /, "") || "Late delivery", sub: "Sam chooses, SCO carries it out and closes the issue", why: ["Measured with the same simulations as the rest of the app: things as they are, against this delivery arriving on its day.", `SCO issue ${uid}.`] };
}
/* The part Monday's orders wait for: an SCO issue whose options Sam chooses from (BasketOdds.Engine.Shortage). */
function shortItem() {
  const o = Object.values(OFFERS).find(o => o.issue.startsWith("BO-WAIT-") && (o.waiting || o.chosen)); if (!o) return null;
  const wait = waveWait(); if (!wait.length) return null;
  const its = [...new Set(wait.flatMap(w => w.short.map(s => s.item)))];
  return { key: "wait:" + o.issue, group: "sup", offer: o.issue, posts: [], done: chosenOn(o.issue), kind: "expedite", icon: "rush", tone: "warn", due: "before the trucks load",
    title: `${plural(wait.length, "store order waits", "store orders wait")} for ${its.map(i => `${n0(sum(wait, w => sum(w.short.filter(s => s.item === i), s => s.units)))} ${part(i)}`).join(", ")}`,
    sub: "You choose, SCO carries it out and closes the issue. If a delivery is received first, the issue closes by itself.",
    why: ["Counted from the pick list: an order ships whole or waits, so one missing part holds all of it.", "Likely late is the average: the baskets that wait, times the chance that the part is not here by then. The chance is the one in the first sentence of Today.", "Calling costs nothing and settles which truck to wait for. Every delivery on the road still counts, called or not.", `SCO issue ${o.issue}.`] };
}
/* The options of SCO's issue analysis, to choose from. SCO waits for this answer. */
function optionsHtml(o) {
  return `<div><h4>Your options, from the SCO issue analysis</h4><div class="opts" role="radiogroup" aria-label="Options">${o.options.map(p => `<label class="opt"><input type="radio" name="opt" value="${p.number}"${p.recommended ? " checked" : ""}${CAN ? "" : " disabled"}>
    <span><b>${esc(p.name)}</b>${p.recommended ? ` ${chip("good", "Recommended")}` : ""}<em>${[p.basketsLate === null ? "" : p.basketsWaiting ? `Likely late: ${p.basketsLate < 0.5 ? "under 1" : n0(p.basketsLate)} of ${n0(p.basketsWaiting)} baskets` : `${n0(p.basketsLate)} baskets still late`, p.cost === null ? "" : p.cost >= 0.5 ? `${usd(p.cost)} ${/^Buy/.test(p.name) ? "with the purchase" : "at stake"}` : "no cost"].filter(Boolean).join(", ")}</em><small>${esc(p.description)}</small></span></label>`).join("")}</div>
    <p class="note" style="margin:6px 0 0">SCO is waiting for this answer. It does what you choose, then closes the issue.</p></div>${whatIfHtml(o.whatIf, (o.options.find(p => p.recommended) || {}).name)}`;
}
/* SCO's own scenario analysis of the same options (BasketOdds.SCO.WhatIf): each one tried on a snapshot of
   SCO's data and counted by SCO's dates. Shown apart from the odds, which count how often such dates held. */
function whatIfHtml(w, ours) {
  if (!w) return "";
  const day = `${DOW[dt(w.shipDay).getDay()]} ${MON[dt(w.shipDay).getMonth()]} ${dt(w.shipDay).getDate()}`;
  if (w.status !== "Complete" && w.status !== "Resolved") return `<div><h4>SCO scenario analysis</h4><p class="note">SCO is still trying the options on its data (status: ${esc(w.status)}).</p></div>`;
  const rows = ["Do nothing", "Call the supplier first", "Buy a backup"].map(n => [n, w.options[n]]);
  return `<div><h4>SCO scenario analysis: if every date in SCO holds</h4><table class="dtab wif"><thead><tr><th>Option</th><th class="n">At the dock by ${day}</th><th class="n">Still short</th><th class="n">New purchase</th></tr></thead><tbody>${rows.map(([n, x]) => x
    ? `<tr><td>${esc(n)}${w.recommended === n ? ` ${chip("good", "SCO's pick")}` : ""}</td><td class="n">${n0(x.atDock)}</td><td class="n">${x.stillShort ? n0(x.stillShort) : "none"}</td><td class="n">${x.newPurchase >= 0.5 ? usd(x.newPurchase) : "none"}</td></tr>`
    : `<tr><td>${esc(n)}</td><td colspan="3" class="mut">not possible: nothing to call about or no one to buy from</td></tr>`).join("")}</tbody></table>
    <p class="note">SCO tried each option on its own snapshot of the data: the call moves the truck's ETA to ${day}, the backup adds a purchase order; its real data is not touched. It counts the trucks by their ETA, so it answers "if every date holds" for the ${n0(w.unitsMissing)} units that are missing. The chance in the options above counts how often such dates really held.${ours && w.recommended && ours !== w.recommended ? ` That is why the picks differ: SCO trusts every date, the recommended option above weighs how often they held.` : ""} Your choice is kept on the SCO run as well.</p></div>`;
}
async function chooseOption(it, number, note) {
  const o = OFFERS[it.offer], p = o.options.find(x => x.number === number);
  drawerBusy(`SCO is carrying out: ${p.name}`, "It takes about 5 seconds");
  await post(`/issues/${encodeURIComponent(it.offer)}/choose`, { option: number, note }, (app, r) => app.showChosen(it.key, it.title, it.offer, r));
}
function openItem(it) {
  if (KEEP.walk && KEEP.walk.key === "appr") KEEP.walk.item = it.key;
  if (it.kind === "order") { orderDrawer(it.promise); return; }
  const walk = !!walkAt(), d = it.done, left = walk ? 0 : openItems().filter(i => i.key !== it.key && i.group === it.group && i.kind !== "order").length;
  const offer = OFFERS[it.offer], choose = !d && !!offer && offer.waiting && offer.options.length > 1;
  const doneTxt = !d ? "" : d.status === "chosen" ? `${esc(d.name)}, chosen by ${esc(d.by)} at ${d.at}. ${esc(d.note)} To change it, undo it in History.` : d ? `${d.status === "rejected" ? "Rejected" : d.status === "done" ? "Checked" : "Approved"} by ${esc(d.by)} at ${d.at}${d.note ? ": " + esc(d.note) : ""}. ${d.status === "rejected" ? "Kept in History." : it.kind === "buy" ? (d.a && d.a.purchaseOrderLine ? "Purchase order " + esc(short(d.a.purchaseOrderLine)) + " is in SCO. " : "The order goes to SCO on its order day. ") + "It counts as on the way; SCO issue " + d.uid + " closes when it arrives." : "SCO issue " + ((d.a && d.a.scoIssue) || d.uid) + "."}` : "";
  const foot = d ? `<div class="result ${d.status === "rejected" ? "no" : ""}">${doneTxt}</div>${walk ? "" : `<div class="acts">${left ? `<button class="btn pri" id="next">Next decision (${left} left)</button>` : `<button class="btn pri" id="fin">Close</button>`}</div>`}`
    : choose ? `<textarea id="note" maxlength="400" placeholder="Note (needed to do nothing). It goes on the SCO issue and to History."></textarea><div class="acts"><button class="btn pri" id="choose"${DIS}>Choose</button></div>`
    : `<textarea id="note" placeholder="${it.lotsMove ? "Where did the lots go, and how did they look? It goes on the SCO issue." : it.noteNeeded ? "What did you check? It goes on the SCO issue." : "Note (needed to reject). It goes to History."}"></textarea><div class="acts">${it.noteNeeded ? "" : `<button class="btn" id="rej"${DIS}>Reject</button>`}<button class="btn pri" id="ok"${DIS}>${it.okLabel}${walk ? andNext() : left ? " and next" : ""}</button></div>`;
  openDrawer(`${dhead(chip(it.tone, it.due === "Now" ? "Happening now" : "Due " + it.due), it.title, it.sub)}
    <div class="db">${!d && it.skip ? `<div class="skip"><b>If you skip it:</b> ${esc(it.skip)}</div>` : ""}${!d && it.notice ? explain(esc(it.notice)) : ""}${it.stats ? statsHtml(it.stats) : ""}${choose ? optionsHtml(offer) : ""}${it.lots && it.lots.length ? lotsHtml(it.lots, it.lotsMove) : ""}
      ${it.chart ? `<div><h4>${esc(part(it.buy.item))}: units due vs still to arrive</h4><div class="legend" style="margin-bottom:6px"><span><i class="ln" style="background:var(--s1)"></i>Due so far</span><span><i class="ln" style="background:var(--s2)"></i>Still to arrive, 9 in 10</span></div><div class="fig" id="dcurve" style="height:200px"></div></div>` : ""}
      ${it.table ? `<div><h4>Lines</h4>${tableHtml(it.table)}</div>` : ""}
      <div><h4>Why we recommend it</h4><ul class="why">${it.why.filter(Boolean).map(w => `<li>${esc(w)}</li>`).join("")}</ul></div>
      ${offer && offer.recommendation ? `<div><h4>SCO issue analysis</h4><p style="margin:0">${esc(offer.recommendation)}</p><p class="note" style="margin:4px 0 0">Decision path in SCO: ${esc(offer.path)}</p></div>` : ""}</div>
    <div class="df">${foot}</div>`, dr => {
    if (it.chart) curveFor(it.buy.item, dr.querySelector("#dcurve"));
    const ok = dr.querySelector("#ok"), rej = dr.querySelector("#rej"), note = dr.querySelector("#note"), nx = dr.querySelector("#next"), fin = dr.querySelector("#fin");
    const need = () => { note.style.borderColor = "var(--crit)"; note.placeholder = it.noteNeeded ? "Write what you checked first." : "Write why you reject it first."; note.focus(); };
    const ch = dr.querySelector("#choose");
    if (ch) {
      const picked = () => { const x = dr.querySelector("input[name=opt]:checked"); return x ? Number(x.value) : null; };
      const label = () => { const p = offer.options.find(o => o.number === picked()); ch.textContent = p ? `Choose: ${p.name}` : "Choose"; };
      dr.querySelectorAll("input[name=opt]").forEach(x => { x.onchange = label; }); label();
      ch.onclick = () => {
        const n = picked(), p = offer.options.find(o => o.number === n);
        if (!p) return toast("Pick one of the options first.");
        if (p.name === "Do nothing" && !note.value.trim()) { note.style.borderColor = "var(--crit)"; note.placeholder = "Write why nothing is done first."; note.focus(); return; }
        chooseOption(it, n, note.value.trim());
      };
    }
    if (ok) ok.onclick = () => { if (it.noteNeeded && !note.value.trim()) return need(); decide([it], "approve", note.value.trim(), true); };
    if (rej) rej.onclick = () => { if (!note.value.trim()) return need(); decide([it], "reject", note.value.trim(), true); };
    if (nx) nx.onclick = () => SELF.openNext(it.key);
    if (fin) fin.onclick = leaveDrawer;
  });
}
/* A write in progress: the drawer stays, covered, until the API answers. */
function drawerBusy(title, sub) {
  drawer.querySelectorAll(".df .btn").forEach(b => { b.disabled = true; });
  drawer.classList.add("busy");
  drawer.insertAdjacentHTML("beforeend", `<div class="dbusy" role="status"><i class="spin"></i><b>${esc(title)}</b><span>${esc(sub)}</span></div>`);
}
/* Each suggestion is one POST /actions; a group (all expired lots) is one POST per line. */
async function decide(list, decision, note, thenNext) {
  if (!CAN) return toast("Signed in as a viewer: reading only.");
  const posts = list.flatMap(it => it.posts || []);
  if (!posts.length) return toast("Nothing left to decide here.");
  drawer.querySelectorAll(".df .btn").forEach(b => { b.disabled = true; });
  const stay = thenNext && wrap.classList.contains("open");
  if (stay) { drawer.classList.add("busy"); drawer.insertAdjacentHTML("beforeend", `<div class="dbusy"><i class="spin"></i><b>Saving</b><span>Writing the audit trail and the SCO issue</span></div>`); }
  else toast(posts.length > 1 ? `Saving ${posts.length} decisions` : "Saving");
  let saved = 0, last = null, failed = "";
  for (const p of posts) {
    try { last = await call("/actions", { kind: p.kind, ref: p.ref, decision, note }); saved++; } catch (e) {
      if (e.status === 401) return signOut("Signed out: the API no longer accepts this user.");
      failed = e.status === 409 ? "Already decided in the meantime: the screen now shows what is saved." : e.message; break;
    }
  }
  const skip = list[0].key;
  if (!(stay && saved)) { closeDrawer(); busyApp(true); }
  refresh(app => {
    toast(failed && !saved ? failed : saved ? `${list.length > 1 ? list.length + " decisions" : list[0].title}: ${decision === "reject" ? "rejected" : list[0].noteNeeded ? "checked" : "approved"}${saved === 1 && last ? ". SCO issue " + (last.scoIssue || last.uid) : ""}` : "Nothing was saved" + (failed ? " " + failed : ""));
    if (thenNext && saved) app.openNext(skip); else if (thenNext) KEEP.walk = null;
  });
}

/* ---------- table with filters, sort and CSV ---------- */
function dataTable(host, cfg) {
  const st = host._st || (host._st = { f: { ...(cfg.preset || {}) }, sort: cfg.sort || null, dir: cfg.dir || 1, show: cfg.page || 15 });
  const filtered = () => cfg.rows.filter(r => (cfg.filters || []).every(f => { const v = st.f[f.key]; return v == null || v === "" || v === "all" || f.test(r, v); }));
  const draw = () => {
    let rows = filtered();
    const n = rows.length;
    if (st.sort) { const c = cfg.cols.find(c => c.key === st.sort); rows = rows.slice().sort((a, b) => { const x = c.sortv ? c.sortv(a) : a[c.key], y = c.sortv ? c.sortv(b) : b[c.key]; return (x > y ? 1 : x < y ? -1 : 0) * st.dir; }); }
    const fil = (cfg.filters || []).map(f => {
      if (f.type === "search") return `<input class="search" data-f="${f.key}" placeholder="${esc(f.label)}" aria-label="${esc(f.label)}" value="${esc(st.f[f.key] || "")}">`;
      if (f.type === "select" && !f.options.length) return "";
      if (f.type === "select") return `<select class="fsel" data-f="${f.key}" aria-label="${esc(f.label)}"><option value="all">${esc(f.label)}: all</option>${f.options.map(o => `<option value="${esc(o[0])}"${st.f[f.key] === o[0] ? " selected" : ""}>${esc(o[1])}</option>`).join("")}</select>`;
      const cur = st.f[f.key] || "all";
      return `<div class="fchips" role="group" aria-label="${esc(f.label)}"><button data-c="${f.key}" data-v="all" aria-pressed="${cur === "all"}">All<span>${cfg.rows.length}</span></button>${f.options.map(o => `<button data-c="${f.key}" data-v="${esc(o[0])}" aria-pressed="${cur === o[0]}">${esc(o[1])}<span>${cfg.rows.filter(r => f.test(r, o[0])).length}</span></button>`).join("")}</div>`;
    }).join("");
    const active = Object.values(st.f).some(v => v && v !== "all");
    host.innerHTML = `<div class="filters">${fil}<span class="count">${n} of ${cfg.rows.length} ${esc(cfg.noun || "rows")}${active ? ` <button class="inl" data-clear>Clear filters</button>` : ""}<button class="inl" data-csv title="Download what you see as a CSV file">CSV</button></span></div>
      <div class="tw"><table><thead><tr>${cfg.cols.map(c => `<th class="${c.r ? "r " : ""}${c.hide ? "hide-m" : ""}"${st.sort === c.key ? ` aria-sort="${st.dir > 0 ? "ascending" : "descending"}"` : ""}>${c.nosort ? esc(c.label) : `<button data-s="${c.key}">${esc(c.label)}${st.sort === c.key ? (st.dir > 0 ? " &#9650;" : " &#9660;") : ""}</button>`}</th>`).join("")}</tr></thead>
      <tbody>${rows.slice(0, st.show).map((r, i) => `<tr${cfg.onRow ? ` class="click" data-i="${i}"` : ""}>${cfg.cols.map(c => `<td class="${c.r ? "r tn " : ""}${c.hide ? "hide-m" : ""}">${c.render ? c.render(r) : esc(r[c.key])}</td>`).join("")}</tr>`).join("")}</tbody></table></div>
      ${n ? (n > st.show ? `<div class="more"><button class="btn ghost" data-more>Show ${Math.min(30, n - st.show)} more (${n - st.show} left)</button></div>` : "") : `<div class="empty">${esc(cfg.empty || "Nothing matches these filters.")}</div>`}`;
    host.querySelectorAll("[data-f]").forEach(e => { e.oninput = () => { st.f[e.dataset.f] = e.value; st.show = cfg.page || 15; const pos = e.selectionStart; draw(); const n2 = host.querySelector(`[data-f="${e.dataset.f}"]`); if (n2 && n2.tagName === "INPUT") { n2.focus(); n2.setSelectionRange(pos, pos); } }; });
    host.querySelectorAll("[data-c]").forEach(b => b.onclick = () => { st.f[b.dataset.c] = b.dataset.v; st.show = cfg.page || 15; draw(); });
    host.querySelectorAll("[data-s]").forEach(b => b.onclick = () => { st.dir = st.sort === b.dataset.s ? -st.dir : 1; st.sort = b.dataset.s; draw(); });
    const cl = host.querySelector("[data-clear]"); if (cl) cl.onclick = () => { st.f = {}; draw(); };
    const mo = host.querySelector("[data-more]"); if (mo) mo.onclick = () => { st.show += 30; draw(); };
    host.querySelector("[data-csv]").onclick = () => csv(cfg, rows);
    if (cfg.onRow) host.querySelectorAll("tbody tr").forEach(tr => tr.onclick = () => cfg.onRow(rows[+tr.dataset.i]));
    bindTips(host);
  };
  draw();
}
function csv(cfg, rows) {
  const cols = cfg.cols.filter(c => c.label);
  const cell = v => { const s = String(v ?? ""); return /[",\n]/.test(s) ? '"' + s.replace(/"/g, '""') + '"' : s; };
  const val = (c, r) => c.csv ? c.csv(r) : c.render ? c.render(r).replace(/<[^>]+>/g, " ").replace(/\s+/g, " ").trim() : r[c.key];
  const text = [cols.map(c => cell(c.label)).join(","), ...rows.map(r => cols.map(c => cell(val(c, r))).join(","))].join("\n");
  const a = document.createElement("a");
  a.href = URL.createObjectURL(new Blob([text], { type: "text/csv" }));
  a.download = (cfg.noun || "rows").replace(/\s+/g, "-") + "-" + AS + ".csv";
  a.click(); setTimeout(() => URL.revokeObjectURL(a.href), 1000);
  toast(`${rows.length} ${cfg.noun || "rows"} saved as CSV`);
}

/* ---------- pages ---------- */
const NAV = [
  [null, [["today", "Today", "today"], ["inbound", "Suppliers", "truck"], ["expiry", "Stock and lots", "shelf"], ["humidity", "Humidity", "humidity"], ["orders", "Store orders", "orders"], ["simulator", "Promise an order", "sim"], ["accuracy", "Proof", "trust"], ["history", "History", "hist"]]],
];
/* Where each contest task lives, shown small in the menu (not on the phone bar). */
const TASKTAG = { today: "Task 4", inbound: "Task 1", expiry: "Task 2", humidity: "Task 3" };
/* Pages that share one menu item; each shows the others as a switch at the top. */
const GROUPS = [[["inbound", "Late deliveries"], ["suppliers", "On-time KPI"], ["purchases", "Purchases"]]];
const groupOf = p => GROUPS.find(g => g.some(x => x[0] === p));
const inNav = (id, p) => id === p || (groupOf(p) || []).some(x => x[0] === id) && groupOf(p)[0][0] === id;
const SHORT = { today: "Today", inbound: "Suppliers", expiry: "Stock", humidity: "Humidity", orders: "Orders", simulator: "Promise", accuracy: "Proof", history: "History" };
let page = KEEP.page || "today";
const tab = KEEP.tab;
const main = document.getElementById("main");
function badgeFor(id) {
  if (id === "today") { const n = todayTasks().filter(t => !t.done).length; return n ? `<span class="badge">${n}</span>` : ""; }
  if (id === "inbound") { const n = lateNow().length; return n ? `<span class="badge soft">${n}</span>` : ""; }
  if (id === "humidity") { const n = todayTasks().filter(t => t.hum && !t.done && t.hum.spell.riskLevel === "Critical").length; return n ? `<span class="badge soft">${n}</span>` : ""; }
  return "";
}
function renderNav() {
  const btn = ([id, label, ic], short) => `<button class="nav" data-p="${id}"${inNav(id, page) ? ' aria-current="page"' : ""}><svg viewBox="0 0 24 24">${IC[ic]}</svg>${short ? SHORT[id] : label}${!short && TASKTAG[id] ? `<span class="ntag">${TASKTAG[id]}</span>` : ""}${badgeFor(id)}</button>`;
  document.getElementById("nav").innerHTML = NAV.map(([g, list]) => (g ? `<div class="ngroup">${g}</div>` : "") + list.map(p => btn(p)).join("")).join("");
  const all = NAV.flatMap(g => g[1]);
  document.getElementById("bottom").innerHTML = all.filter(p => SHORT[p[0]]).map(p => btn(p, true)).join("");
  document.querySelectorAll("[data-p]").forEach(b => b.onclick = () => go(b.dataset.p));
}
function go(p, t) { page = KEEP.page = p; if (t) tab[p] = t; try { window.history.replaceState(null, "", "#" + p); } catch (e) { /* file preview */ } leaveDrawer(); render(); scrollTo(0, 0); }
const RUNDAY = String(D.run.startedAt || "").slice(0, 10);
const asof = `<span class="pill" title="Planning run on ${esc(RUNDAY ? fdw(RUNDAY) : "")} at ${RUNAT} your time">${"<i></i>"}Data as of ${fdw(AS)}</span>`;
/* The KPI as SCO computes it right now (its KPI API), next to the screen that uses it. */
const scoLine = (names, extra) => { const ks = names.map(n => ((D.health || {}).scoKpis || []).find(k => k.name === n)).filter(k => k && k.value != null); if (!ks.length) return "";
  return `<div class="feed sco">${icon("trust", "info")}<div><b>In SCO now:</b> ${ks.map(k => `${esc(k.label)} <b>${k.valueType === "percentage" ? k.value + "%" : n0(k.value)}</b>${KEEP.how ? ` <span class="tn muted">(KPI ${esc(k.name)})</span>` : ""}`).join("; ")}${KEEP.how ? `, from the ${[...new Set(ks.map(k => k.cube))].map(esc).join(" and ")} cube${ks.length > 1 && new Set(ks.map(k => k.cube)).size > 1 ? "s" : ""}` : ""}.${extra ? " " + extra : ""} <a class="inl" href="${DASHBOARD}" target="_blank" rel="noopener" title="SCO asks you to sign in as sam once">Open the SCO dashboard</a></div></div>`; };
const head = (t, s, right) => `<div class="head"><div><h1>${t}</h1>${s ? `<p>${s}</p>` : ""}</div><div style="display:flex;gap:8px;flex-wrap:wrap;align-items:center">${right || ""}${asof}</div></div>`;
function tabsHtml(id, list) {
  const cur = tab[id] || list[0][0];
  return `<div class="tabs" role="tablist">${list.map(([k, label, n]) => `<button role="tab" data-t="${k}" aria-selected="${k === cur}">${label}${n != null ? `<span>${n}</span>` : ""}</button>`).join("")}</div>`;
}
function bindTabs(id) { main.querySelectorAll("[data-t]").forEach(b => b.onclick = () => { tab[id] = b.dataset.t; render(); }); }
const kpiBtn = (go_, l, v, small, c) => `<button class="kpi" data-go="${go_}"><div class="l">${l}</div><div class="v">${v}${small ? `<small>${small}</small>` : ""}</div><div class="c">${c}</div></button>`;
function bindGo(root) { root.querySelectorAll("[data-go]").forEach(b => b.onclick = () => { const [p, t] = b.dataset.go.split(":"); go(p, t); }); }
const revenueAtRisk = () => sum(M.revenue, r => r.atRisk);

/* ---------- the 2-minute tour ---------- */
/* Eight steps through the screens a first visitor should see: the day, the four tasks, then
   what only the odds give. Each "Next" opens the next one. Hidden, it stays hidden until the tab is closed. */
const TOUR = [
  ["Sam's Monday", "The day as a list, each line ticked off.", () => { if (KEEP.howBefore === undefined) KEEP.howBefore = !!KEEP.how; KEEP.how = true; go("today"); }, "#main .headline",
    "The app opens on the next working day after the data, as a list in the order of the day: dock, pick, humid zones, calls, purchase decisions, expired stock. Each line names its lots, zones or purchase orders, and its box writes: in a humid zone you choose and SCO carries it out, a call sets the delivery's ETA in SCO. Show how it works (on now) labels the SCO tables and API behind each line."],
  ["Task 1: late suppliers", "Deliveries past the committed day, and the on-time KPI.", () => go("inbound"), "#main .kpis",
    "Every delivery not received yet, against the day the supplier committed to, with what to say on the call. Under \"SCO waits for your choice\", each late purchase is an SCO issue whose analysis lists the options with their cost: choose one and SCO does it and closes the issue. The On-time KPI tab is the SCO cube and Business KPIs, against the committed and the requested day."],
  ["Task 2: next lot", "The lot to pick first, from the REST API.", () => { tab.expiry = "pick"; go("expiry"); }, "#main section.panel",
    "GET /lots/next: in stock, not expired, more than 21 days of shelf life, earliest expiry first, with the lots it skipped and why. Give the units to pick and it lists the lots that cover them."],
  ["Task 3: humidity", "Forecast per zone, an SCO issue per humid spell.", () => go("humidity"), ".zonecards",
    "Open-Meteo through an SCO Data Integration pipeline, estimated per zone, against each product's limit. Every humid spell is an SCO issue with the lots it exposes and options to choose from: SCO carries out the one you pick."],
  ["Task 4: the dashboard", "The warehouse KPIs on one screen, here and in SCO.", () => go("today"), "#wkpis",
    "Supplier on time, orders ready, % of stock that cannot go to stores, humid zones and late store orders, each tagged with its task and the hour of its line on the list. Above them: revenue by basket and the same KPIs as an SCO dashboard (IRIS BI). Promise an order and Proof show what else the simulation does."],
  ["Odds, not dates", "Each order with its chance to ship on time.", () => { tab.orders = "list"; go("orders"); }, "#main .kpis",
    "A single expected date hides the risk. Basket Odds plays the coming weeks many times, each delivery arriving as late as that supplier really has been, and counts how often each store order ships on its committed day. The range under the average is what 8 simulations in 10 give."],
  ["How many can I promise?", "The safe most for a day, and what to buy for more.", () => { tab.simulator = "sim"; go("simulator"); }, "#main .g-sim",
    "Pick a basket, a quantity and a day. It answers with the chance, checked against every order already accepted, the most you can promise safely without buying, and what to buy by when to promise more. Promise it and it becomes an SCO sales order, checked again every morning."],
  ["Can you trust the odds?", "The same method, tested on past mornings.", () => go("accuracy"), "#main .brief",
    "Each past morning was asked again with only what was known that day, then compared with what really arrived, including mornings the engine never learned from. It also says where it was too hopeful, so you know how far to trust each number."],
];
/* Back from "Hide": the tour bar shows again, from step 1. */
function tourAgain() { try { sessionStorage.removeItem("bo.tour"); localStorage.removeItem("bo.tour"); } catch (e) { /* private mode */ } KEEP.tourOff = false; KEEP.tour = 0; KEEP.tourCur = null; go("today"); }
function tourOff() { try { return sessionStorage.getItem("bo.tour") === "off"; } catch (e) { return false; } }
let tourPlace = null;
function tourClear() { if (tourPlace) { removeEventListener("scroll", tourPlace); removeEventListener("resize", tourPlace); tourPlace = null; } document.querySelectorAll(".tspot").forEach(e => e.classList.remove("tspot")); ["tbub", "tdim", "tblock"].forEach(id => { const b = document.getElementById(id); if (b) b.remove(); }); }
function tourBar() {
  tourClear();
  if (tourOff() || KEEP.tourOff) return;
  const at = KEEP.tourCur != null ? KEEP.tourCur : KEEP.tour || 0, done = at >= TOUR.length, nx = TOUR[Math.min(at, TOUR.length - 1)];
  main.insertAdjacentHTML("afterbegin", `<div class="tour"><b>2-minute tour</b>
    <ol>${TOUR.map((t, i) => `<li class="${i < at ? "done" : i === at ? "on" : ""}"><button data-tour="${i}">${i + 1}. ${esc(t[0])}</button></li>`).join("")}</ol>
    <span class="tnext">${done ? "That is the tour. Everything else is in the menu." : esc(nx[1])}</span>
    ${done ? "" : `<button class="btn pri sm" id="tourGo">${at ? "Next step" : "Start the tour"}</button>`}<button class="inl" id="tourOff">Hide</button></div>`);
  main.querySelectorAll("[data-tour]").forEach(b => b.onclick = () => tourRun(+b.dataset.tour));
  const g = main.querySelector("#tourGo"); if (g) g.onclick = () => tourRun(at);
  main.querySelector("#tourOff").onclick = () => { KEEP.tourOff = true; try { sessionStorage.setItem("bo.tour", "off"); } catch (e) { /* private mode */ } render(); };
}
/* One step: open the screen, light up the part to look at, and say what it shows. */
function tourRun(i) {
  KEEP.tour = i + 1; KEEP.tourCur = i;
  TOUR[i][2]();
  setTimeout(() => {
    tourClear();
    const el = document.querySelector(TOUR[i][3]);
    if (!el) return;
    el.classList.add("tspot");
    const phone = matchMedia("(max-width: 860px)").matches;
    const tall = el.getBoundingClientRect().height > innerHeight * 0.45;
    el.scrollIntoView({ block: phone || tall ? "start" : "center", behavior: "smooth" });
    const last = i === TOUR.length - 1;
    document.body.insertAdjacentHTML("beforeend", `<div class="tblock" id="tblock"></div><div class="tdim" id="tdim"></div><div class="tbub" id="tbub" role="dialog" aria-label="Tour step ${i + 1}">
      <span class="tn">${i + 1} of ${TOUR.length}</span><b>${esc(TOUR[i][0])}</b><p>${esc(TOUR[i][4])}</p>
      <div><button class="inl" id="tbX">End tour</button><button class="btn pri sm" id="tbN">${last ? "Done" : "Next: " + esc(TOUR[i + 1][0])}</button></div></div>`);
    const bub = document.getElementById("tbub"), dim = document.getElementById("tdim"), place = () => {
      const r = el.getBoundingClientRect(), h = bub.offsetHeight, w = bub.offsetWidth;
      Object.assign(dim.style, { top: r.top - 8 + "px", left: r.left - 8 + "px", width: r.width + 16 + "px", height: r.height + 16 + "px" });
      const below = r.bottom + 12 + h < innerHeight, above = r.top - h - 12 >= 12, top = below ? r.bottom + 12 : above ? r.top - h - 12 : innerHeight - h - 16;
      if (phone) return; // on a phone the bubble sits fixed above the bottom bar (CSS)
      bub.style.top = Math.min(top, innerHeight - h - 12) + "px";
      bub.style.left = Math.max(12, Math.min(r.left, innerWidth - w - 12)) + "px";
    };
    tourPlace = place; addEventListener("scroll", place, { passive: true }); addEventListener("resize", place);
    setTimeout(place, 400); place();
    // The screen is locked while the tour runs: a tap outside the bubble points back to it.
    document.getElementById("tblock").onclick = () => { bub.classList.remove("nudge"); void bub.offsetWidth; bub.classList.add("nudge"); document.getElementById("tbN").focus(); };
    document.getElementById("tbN").focus({ preventScroll: true });
    // The tour turns "Show how it works" on for its steps; at the end it goes back to what it was.
    const howBack = () => { if (KEEP.howBefore !== undefined) { KEEP.how = KEEP.howBefore; delete KEEP.howBefore; } };
    document.getElementById("tbX").onclick = () => { tourClear(); howBack(); KEEP.tour = TOUR.length; KEEP.tourCur = null; if (wrap.classList.contains("open")) closeDrawer(); render(); };
    document.getElementById("tbN").onclick = () => { if (last) { tourClear(); howBack(); KEEP.tourCur = null; render(); } else tourRun(i + 1); };
  }, 250);
}

/* ===== Today ===== */
/* Sam's Monday screen: one line per contest problem, the warehouse KPIs of task 4, the
   decisions grouped by problem, and the deliveries to chase. */
const lateNow = () => INB.filter(x => x.daysLate > 0).sort((a, b) => b.daysLate - a.daysLate || (a.committed < b.committed ? -1 : 1));
const dueSoon = () => INB.filter(x => !x.daysLate && x.committed && days(AS, x.committed) <= 7);
const supOnTime = () => { const d = sum(M.suppliers, s => s.delivered); return d ? sum(M.suppliers, s => s.onTimeCommitted) / d : 0; };
/* Stock on a day: expired by then, under the 21-day store rule on that day, or store ready.
   Value at the average unit cost per item, as in SCO. */
function shelfOn(day) {
  const end = addDays(day, 21), cost = Object.fromEntries(D.shelf.byItem.map(i => [i.item, i.unitCost || 0]));
  const u = { expired: 0, under21: 0, usable: 0, expiredValue: 0, under21Value: 0, end, lots: [] };
  M.lots.forEach(l => { if (!(l.units > 0)) return; const e = String(l.expires || "").slice(0, 10);
    const k = !e ? "usable" : e <= day ? "expired" : e <= end ? "under21" : "usable"; u[k] += l.units;
    if (k !== "usable") { const v = l.units * (cost[l.item] || 0); u[k + "Value"] += v; u.lots.push({ ...l, state: k, value: v, itemName: part(l.item), daysLeft: days(day, e) }); } });
  u.all = u.expired + u.under21 + u.usable; u.share = u.all ? (u.expired + u.under21) / u.all : 0;
  return u;
}
const notReady = () => shelfOn(NEXTWORK).share;
const DASHBOARD = "/csp/sc/_DeepSee.UserPortal.DashboardViewer.zen?DASHBOARD=Basket%20Odds/Basket%20Odds.dashboard";
const shipUnits = x => sum(x.lines, l => l.units);
const waitingFor = () => new Set(((M.wave || {}).orders || []).flatMap(o => o.short.map(s => s.item)));
const shipWhat = x => { const w = waitingFor(), ps = [...new Set(x.lines.slice().sort((a, b) => w.has(b.item) - w.has(a.item)).map(l => part(l.item)))]; return ps.slice(0, 2).join(", ") + (ps.length > 2 ? ` and ${ps.length - 2} more` : ""); };
const shipPOs = x => [...new Set(x.lines.map(l => l.po).filter(Boolean))].map(p => "PO " + short(p)).join(", ");
const history = D.decided.map(a => ({ uid: a.uid, kind: a.kind, status: a.status, what: whatOf(a), note: (a.status === "cancelled" || a.status === "withdrawn") && a.lastEvent ? [String(a.note || "").replace(/\.+$/, ""), `Undone by ${who(a.lastEvent.by)} ${whenAt(a.lastEvent.at)}: ${String(a.lastEvent.note || "").replace(/^[^:]*: /, "")}`].filter(Boolean).join(". ") : a.note, by: who(a.decidedBy), at: locStamp(a.decidedAt), ts: +(stamp(a.decidedAt) || 0), issue: a.scoIssue, a }))
  .concat(D.promised.map(o => ({ uid: o.uid, kind: "order", status: o.status === "cancelled" ? "cancelled" : "promised", what: `Promise ${n0(o.baskets)} ${prod(o.product)} to ${store(o.customer)} by ${fd(o.by)}`, note: o.note, by: o.createdBy, at: locStamp(o.createdAt), ts: +(stamp(o.createdAt) || 0), issue: o.uid, o })))
  .sort((x, y) => y.ts - x.ts);
function lateRow(x) {
  return `<div class="row" data-ship="${esc(x.shipment)}">${icon("truck", x.daysLate > 3 ? "crit" : x.daysLate ? "serious" : "info")}
    <div><div class="t">${esc(sup(x.supplier))}: ${esc(shipWhat(x))}</div><div class="s">${esc(shipPOs(x) || "No purchase order on the shipment")}, committed ${fd(x.committed)}${x.eta ? ", expected " + fd(x.eta) : ""}</div></div>
    <div class="impact"><b>${x.daysLate ? x.daysLate + " d" : fd(x.committed)}</b><span>${x.daysLate ? "late by " + DOW[dt(NEXTWORK).getDay()] : "due"}</span></div></div>`;
}
/* The day Sam works on: the next working day after the data (Friday's data, Monday's plan). */
const DAYL = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"];
const dayName = s => DAYL[dt(s).getDay()];
const WAVE = M.wave || { shipDay: NEXTWORK, minDays: 21, orders: [], parts: [] };
const waveOk = () => WAVE.orders.filter(o => o.complete), waveWait = () => WAVE.orders.filter(o => !o.complete);
/* The next delivery that brings a part, for an order that waits for stock. */
/* Monday's pick list by order, so every page tells the same story as Today. */
const WSTAT = new Map(WAVE.orders.map(o => [o.id, o]));
const waveShort = o => { const w = WSTAT.get(o.id); return w && !w.complete ? w.short : []; };
/* An order on the pick list misses nothing, even if the run (before the receipts) said it did. */
const missItem = o => { const w = WSTAT.get(o.id); return w && w.complete ? null : (waveShort(o)[0] || {}).item || o.part; };
function waveCell(o) {
  const w = WSTAT.get(o.id); if (!w) return '<span class="note">Later</span>';
  if (w.complete) return chip("good", "On the list");
  return chip(w.onArrival ? "warn" : "crit", "Waits: " + w.short.map(s => n0(s.units) + " " + part(s.item)).join(", "));
}
const nextIn = item => INB.filter(x => x.lines.some(l => l.item === item)).map(x => x.eta || x.committed).filter(Boolean).sort()[0];
/* Suppliers to call, the one whose delays cost the most baskets first. */
const callList = () => M.suppliers.map(s => ({ s, late: lateNow().filter(x => x.supplier === s.id) })).filter(r => r.late.length).sort((a, b) => b.s.lateBaskets - a.s.lateBaskets || b.late.length - a.late.length);
const arriving = () => INB.filter(x => String(x.eta || x.committed || "").slice(0, 10) === NEXTWORK);
/* A delivery marked "Here" at the dock is received in SCO (delivered, its lines in stock): from then
   on no screen counts it as late or awaited. The next morning's run counts its lots as stock. */
const isHere = sh => !!(SHIP[sh] || {}).received;
INB.forEach(x => { if (x.received) { x.one = decisions["task:" + NEXTWORK + "|receive:" + x.shipment]; x.here = x.one || { at: x.received.slice(11, 16) }; x.daysLate = 0; } });
/* What came in covers the orders waiting for it, in list order: they join the pick list of the
   day, so Today, the pick list and Store orders all read the same plan. */
const NEWLOTS = INB.flatMap(x => x.newLots || []).filter(l => l.expires && String(l.expires).slice(0, 10) > addDays(NEXTWORK, WAVE.minDays)); // a label too short for a store frees no order
const DOCKGOT = {}; NEWLOTS.forEach(l => { DOCKGOT[l.item] = (DOCKGOT[l.item] || 0) + l.units; });
WAVE.orders.forEach(o => { if (!o.complete && o.onArrival && o.short.every(x => (DOCKGOT[x.item] || 0) >= x.units)) {
  o.short.forEach(x => { DOCKGOT[x.item] -= x.units; }); o.fromDock = o.short; o.short = []; o.complete = true; } });
const hereChip = x => chip("good", `Received ${DOW[dt(NEXTWORK).getDay()]}${x.here && x.here.at ? ", " + x.here.at : ""}`);
const workWeek = () => { const out = []; let d = NEXTWORK; while (out.length < 5) { if (dt(d).getDay() % 6) out.push(d); d = addDays(d, 1); } return out; };
const hourOf = s => String(s).slice(11, 16);
/* Humidity, one line per zone: the spells of a zone until the end of the next working day,
   checked or moved together (each one is still its own SCO issue). */
function humZoneItems() {
  const by = {};
  // Spells that are over before the working day (Friday's, the weekend's) stay on the Humidity page with their SCO issue.
  D.spells.filter(s => String(s.startHour).slice(0, 10) <= NEXTWORK && String(s.endHour).slice(0, 10) >= NEXTWORK).forEach(s => (by[s.zoneCode] = by[s.zoneCode] || []).push(s));
  return ["DOCK", "PERIM", "CORE"].filter(z => by[z]).map(z => {
    const list = by[z].sort((a, b) => (a.startHour < b.startHour ? -1 : 1));
    const top = list.slice().sort((a, b) => (b.riskLevel === "Critical") - (a.riskLevel === "Critical") || b.peakHumidity - a.peakHumidity)[0];
    const it = humItem(top), open = list.filter(s => !decisions["hum:" + s.uid]);
    const crit = list.find(s => s.riskLevel === "Critical");
    const lots = {}; list.forEach(s => (s.exposedLots || []).forEach(l => { lots[l.lot] = l; }));
    it.spell = crit || top; it.key = "humz:" + z; it.posts = open.map(s => ({ kind: "humidity", ref: s.uid }));
    it.done = open.length ? null : decisions["hum:" + list[0].uid];
    it.lots = Object.values(lots);
    // A spell already running when the working day starts (it began over the weekend) is first thing.
    it.firstThing = !!crit && String(crit.startHour).slice(0, 10) < NEXTWORK;
    it.deadline = crit && days(AS, crit.startHour) > 0 ? (it.firstThing ? NEXTWORK + " 07:00:00" : crit.startHour) : null;
    if (list.length > 1) it.sub = list.map(s => `${days(AS, s.startHour) <= 0 ? "Now" : fh(s.startHour)}: up to ${s.peakHumidity}%${s.riskLevel === "Critical" ? ", over the " + s.criticalAbove + "% limit" : ", under the " + s.criticalAbove + "% limit"}`).join(". ");
    if (it.deadline) it.due = it.firstThing ? "first thing" : "by " + hourOf(it.deadline);
    it.why = [...new Set(list.map(s => s.action))].concat([`${list.length} SCO issue${list.length > 1 ? "s" : ""} (${list.map(s => s.uid).join(", ")}): marking it closes ${list.length > 1 ? "them" : "it"} with your note.`, "Hourly forecast for the warehouse, estimated per zone: the dock opens for every truck, the core is far from the doors."]);
    return it;
  }).sort((a, b) => String(a.deadline || "9").localeCompare(String(b.deadline || "9")));
}

/* ===== Today: Sam's list for the next working day ===== */
/* One line per job, in the order of the day. Every line names what it is about (lot, zone,
   purchase order, store order) and has a box that writes: a humidity check closes its SCO
   issue, a call writes the new day to the delivery in SCO, a write-off approves it, the rest
   is a task ticked off (POST /actions kind task), shared by every device, kept in History. */
const taskRef = w => NEXTWORK + "|" + w;
const lotName = l => `${part(l.item)} exp ${fd(l.expires)} (${n0(l.units)}${l.zone || LOT[l.lot] ? ", " + (ZSHORT[l.zone] || lotZone(l.lot)).toLowerCase() : ""})`;
const nameList = (list, f, k) => list.slice(0, k || 2).map(f).join("; ") + (list.length > (k || 2) ? `; ${list.length - (k || 2)} more` : "");
const doneTxt = d => d.text ? esc(d.text) : `Done by ${esc(d.by)} ${d.ago ? esc(d.ago) + " " : ""}at ${esc(d.at)}${d.note ? ": " + esc(d.note) : ""}`;
/* The day's facts the headline, the KPIs and the list all share, so the numbers agree.
   Everything is counted to the day on screen (the next working day), not to the data's day. */
const RUNTS = String(D.run.startedAt || "").replace("T", " ");
const freshCall = c => !!c && String(c.at).replace("T", " ") >= RUNTS; // logged since this morning's run
const lateBy = x => x.committed && x.committed < NEXTWORK ? days(x.committed, NEXTWORK) : 0; // days past the committed day, on the day on screen
const dueOf = x => String(x.eta || x.committed || "").slice(0, 10);
function dayFacts() {
  const ok = waveOk(), wait = waveWait(), arrW0 = WAVE.arrivals || [];
  const here = ok.filter(o => o.fromDock), onArr = wait.filter(o => o.onArrival);
  const waitItems = [...new Set(wait.flatMap(o => o.short.map(x => x.item)))];
  const need = sum(wait, o => sum(o.short, s => Math.max(0, s.units - (DOCKGOT[s.item] || 0))));
  const arrW = arrW0.filter(a => !isHere(a.shipment) && waitItems.includes(a.item)), arrShip = [...new Set(arrW.map(a => a.shipment))];
  // The dock keeps every delivery it had this morning, the ones already here included.
  const arrAll = [...new Set(arrW0.map(a => a.shipment))];
  const dock = [...new Map(arriving().concat(arrAll.map(s => SHIP[s]).filter(Boolean)).map(x => [x.shipment, x])).values()]
    .sort((a, b) => (arrShip.includes(b.shipment) - arrShip.includes(a.shipment)) || (arrAll.includes(b.shipment) - arrAll.includes(a.shipment)) || dueOf(a).localeCompare(dueOf(b)));
  const overdue = dock.filter(x => dueOf(x) < AS), dueMon = dock.filter(x => dueOf(x) === NEXTWORK), between = dock.length - overdue.length - dueMon.length;
  // The call that matters most: the latest delivery past its committed day that carries what
  // the waiting orders miss (it stays the same after the call: the committed day does not move);
  // else the oldest late delivery of the supplier whose delays cost the most baskets.
  const calls = callList();
  const carry = INB.filter(x => x.daysLate > 0 && x.lines.some(l => waitItems.includes(l.item))).sort((a, b) => b.daysLate - a.daysLate);
  const first = carry[0] || (calls[0] && calls[0].late[0]) || null;
  const rest = calls.map(r => ({ ...r, late: r.late.filter(x => !first || x.shipment !== first.shipment) })).filter(r => r.late.length).sort((a, b) => b.late.length - a.late.length);
  // Stock, as on the day on screen: expired by then, or under the store rule on that day.
  const expBy = M.lots.filter(l => l.expires && String(l.expires).slice(0, 10) <= NEXTWORK && l.units > 0);
  const kitEnd = addDays(NEXTWORK, WAVE.minDays);
  const kits = M.lots.filter(l => { const e = String(l.expires || "").slice(0, 10); return e > NEXTWORK && e <= kitEnd && l.units > 0; });
  return { ok, here, ready: ok.length, wait, onArr, waitItems, need, arrW, arrShip, dock, overdue, dueMon, between, first, calls, rest, expBy, kits, kitEnd,
    baskets: sum(ok, o => o.baskets), okLate: ok.filter(o => o.late).length, lateAll: WAVE.orders.filter(o => o.late).length, lots: sum(WAVE.parts, p => p.lots.length) + dockRows().length };
}
const plural = (n, one, many) => `${n0(n)} ${n === 1 ? one : many}`;
/* Late, due and here add up to the deliveries at the dock: a received one counts once, as here. The line and its drawer use this one count. */
function dockCount(F) {
  const open = F.dock.filter(x => !x.here), nHere = F.dock.length - open.length;
  const nLate = open.filter(x => x.daysLate > 0 || (x.committed && String(x.committed).slice(0, 10) < NEXTWORK)).length;
  return { nHere, parts: [nLate ? `${nLate} late` : "", open.length > nLate ? `${open.length - nLate} expected by ${dayName(NEXTWORK)}` : ""].filter(Boolean) };
}
/* The list. Each task: time, title, what it is about, what its box writes and what opens. */
function todayTasks(F) {
  F = F || dayFacts();
  const T = [], all = items(), DAY = dayName(NEXTWORK);
  const task = (w, o) => ({ key: "task:" + taskRef(w), done: decisions["task:" + taskRef(w)], tick: { kind: "task", ref: taskRef(w) }, effect: "Tick: saved for everyone, with your name, in History", ...o });
  if (F.dock.length) {
    const bySup = Object.values(F.arrW.reduce((m, a) => { const k = m[a.supplier] || (m[a.supplier] = { s: a.supplier, u: 0, n: new Set() }); k.u += a.units; k.n.add(a.shipment); return m; }, {})).sort((a, b) => b.u - a.u);
    const { parts, nHere } = dockCount(F);
    T.push(task("receive", { time: "07:30", title: `Receive ${plural(F.dock.length, "delivery", "deliveries")} at the dock`,
      sub: (F.arrShip.length ? `${F.arrShip.length} of them bring the ${esc(F.waitItems.map(part).join(", "))} for the ${F.wait.length} waiting orders. ` : "") + (parts.length ? parts.join(", ") + "." : "All here.") + (nHere && parts.length ? ` ${nHere} already here.` : ""),
      bySup, effect: "Here: SCO shows it delivered and its lots in stock, with your name in History",
      tech: ["SC_Data.SupplyShipment", "SC_Data.ProductInventory", "through the SCO Data API"], open: () => dockDrawer(F) }));
  }
  if (F.ok.length) T.push(task("pick", { time: "08:00", title: `Pick ${plural(F.ok.length, "store order", "store orders")}, ${plural(F.baskets, "basket", "baskets")}`,
    sub: `${F.okLate} past due go first; ${F.lots} lots, oldest expiry first.${F.here.length ? ` ${plural(F.here.length, "of them ships", "of them ship")} from the deliveries already at the dock.` : ""}`,
    tech: ["GET /lots/next rule, whole day", "FEFO, 21 days on arrival"], open: waveDrawer }));
  humZoneItems().forEach(it => {
    const s = it.spell, move = /^Move /.test(it.title), dry = /^Dry /.test(it.title);
    const uids = (it.posts.length ? it.posts.map(p => p.ref) : [s.uid]), lots = it.lots || [];
    T.push({ key: it.key, time: it.firstThing ? "07:00" : it.deadline ? hourOf(it.deadline) : "10:30", hum: it, done: it.done,
      title: it.title + (it.firstThing ? " before you open" : it.deadline ? " by " + hourOf(it.deadline) : ""),
      sub: `Up to ${s.peakHumidity}% ${it.firstThing ? "already at opening" : "from " + (String(s.startHour).slice(0, 10) === NEXTWORK ? hourOf(s.startHour) : fh(s.startHour))}, act above ${s.criticalAbove}%.` + (lots.length ? (move ? ` ${esc(nameList(lots.slice().sort((a, b) => b.units - a.units), lotName, 1))}` : ` ${plural(lots.length, "lot", "lots")}, ${n0(sum(lots, l => l.units))} units.`) : ""),
      tick: { hum: it, note: move ? "Lots moved to the core racks" : dry ? "Dehumidifier on, doors kept shut" : "Lots checked, packaging dry" },
      effect: `Tick: closes SCO issue ${uids.join(", ")} with your note`,
      tech: [`SCO issue${uids.length > 1 ? "s" : ""} ${uids.join(", ")}`, "Open-Meteo via SCO Data Integration"], open: () => openItem(it) });
  });
  if (F.first) {
    const x = F.first, carry = x.lines.filter(l => F.waitItems.includes(l.item)), c = x.lastCall, called = freshCall(c);
    T.push({ key: "call:" + x.shipment, time: "09:00", done: called ? { by: c.by, at: hm(c.at), ago: agoDay(c.at), note: (c.eta ? "new day " + fdw(c.eta) + ". " : "no new day. ") + c.note, a: D.decided.find(a => a.uid === c.uid) } : null,
      title: `Call ${sup(x.supplier)}: ${shipPOs(x) || "shipment " + short(x.shipment)}, ${carry.length ? n0(sum(carry, l => l.units)) + " " + part(carry[0].item) : n0(shipUnits(x)) + " units"}`,
      sub: `Committed ${fd(x.committed)}, ${plural(lateBy(x), "day", "days")} late by ${DAY}.${carry.length ? ` Brings the ${esc(part(carry[0].item))} for the ${F.wait.length} waiting orders${(b => basketUsd(b) ? `, ${n0(b)} baskets, about ${basketUsd(b)}` : "")(sum(F.wait, o => o.baskets || 0))}.` : ""}`,
      tick: { call: x }, tickLabel: "Log the call", effect: "Logging it sets the delivery's new day in SCO and closes its SCO issue; the committed day stays for the KPI",
      tech: ["writes SupplyShipment ETA", "committed day kept for the KPI"], open: () => inboundDrawer(x) });
  }
  if (F.rest.length) {
    const n = sum(F.rest, r => r.late.length), left = F.rest.filter(r => r.late.some(x => !freshCall(x.lastCall)));
    const t = task("calls", { time: "09:15", title: `Call about ${plural(n, "more late delivery", "more late deliveries")}, ${plural(F.rest.length, "supplier", "suppliers")}`,
      sub: "Late per supplier: " + esc(nameList(F.rest, r => `${r.s.name} ${r.late.length}`, 3)) + ".",
      tech: ["Supplier on-time KPI", "each call writes its ETA to SCO"], open: () => callsDrawer(F.rest), rest: F.rest });
    if (!t.done && !left.length) t.done = { text: "Every late delivery called this morning, each call in History" };
    T.push(t);
  }
  const dis = all.find(i => i.key === "discard:all"), now = D.shelf.discardNow.map(x => x.lot), later = F.expBy.filter(l => !now.includes(l.lot));
  if (dis || later.length) {
    const lots = D.shelf.discardNow.map(x => ({ ...x, zone: (LOT[x.lot] || {}).zone })).sort((a, b) => b.units - a.units);
    const pending = dis && !dis.done, wo = lots.length ? (dis && dis.done ? `${lots.length} already expired, written off in SCO but still on the shelf.` : `${lots.length} already expired: write off ${usdk(sum(lots, x => x.value))} that SCO still counts.`) : "";
    const pull = later.length ? ` ${later.length} more expire by ${DAY} morning${pending ? "" : `. Pull all ${lots.length + later.length}, then tick`}.` : "";
    const base = { time: "07:45", title: `Pull ${plural(lots.length + later.length, "expired lot", "expired lots")} off the shelf`, sub: (wo + pull).trim(),
      tech: ["GET /shelf", "write-off approved in Basket Odds"], open: () => expiredDrawer(lots, later, dis) };
    // The write-off first (it needs a confirmation); after it, the lots that expire by the day are a line to tick.
    if (pending) T.push({ ...base, key: "expired", done: null, tick: { decide: dis }, tickLabel: "Write off", effect: "Write-off: you confirm the lots in the next step; it goes to History" });
    else if (later.length) T.push(task("expired", base));
    else T.push({ ...base, key: "expired", done: dis.done, tick: null, effect: "" });
  }
  if (F.kits.length) T.push(task("kits", { time: "14:30", title: `Move ${plural(F.kits.length, "short-dated lot", "short-dated lots")} to the kit bench`,
    sub: `${WAVE.minDays} days or less left on ${DAY}: no store takes them, kits can.`,
    tech: ["21-day store rule", "counted to the shipping day"], open: () => kitsDrawer(F.kits) }));
  /* Buyer decisions only Sam can take: one line that opens them below the list. */
  const appr = all.filter(i => i.group === "sup" || i.group === "ord"), ao = appr.filter(i => !i.done);
  if (appr.length) {
    const cnt = (k, one, many) => { const n = ao.filter(i => i.kind === k).length; return n ? `${n} ${n > 1 ? many : one}` : ""; };
    const red = ao.find(i => i.kind === "reduce");
    const what = [cnt("buy", "purchase", "purchases"), cnt("expedite", "ask to deliver sooner", "asks to deliver sooner"), red ? `${red.posts.length} purchase line${red.posts.length > 1 ? "s" : ""} to cut` : "", cnt("order", "promised order at risk", "promised orders at risk")].filter(Boolean);
    T.push({ key: "appr", time: "10:00", appr: true, done: ao.length ? null : { text: "Every purchase decision taken, each one in History" },
      title: ao.length ? `Decide ${what.join(", ")}` : "Purchase decisions",
      sub: "Only you can approve them. Each one shows the baskets it saves or the money it keeps.",
      tick: null, tickLabel: ao.length ? "Review" : null, effect: "An approved purchase is ordered in SCO; every decision goes to History with your name",
      tech: ["GET /actions", "POST /actions buy, expedite, reduce"], open: () => { KEEP.apprOpen = true; const ap = document.querySelector(".appr"); if (ap) { ap.open = true; if (!ao.length) ap.scrollIntoView({ behavior: "smooth", block: "start" }); } if (ao.length) openItem(ao[0]); } });
  }
  // At the same hour, a humidity deadline goes first: it is the one that cannot wait.
  return T.sort((a, b) => a.time.localeCompare(b.time) || (!!b.hum - !!a.hum));
}
/* A tick. Tasks write at once (and can be unticked); a humidity check, a call and a write-off
   open their drawer first: they need a note or a confirmation, and some cannot be undone. */
async function tickTask(t) {
  if (!CAN) return toast("Signed in as a viewer: reading only.");
  if (!t.tick || t.tick.call || /\|receive$/.test(t.key)) return openLine(t);
  if (t.tick.decide) { KEEP.walk = { key: t.key, time: t.time, item: null }; return openItem(t.tick.decide); }
  if (t.tick.hum) { openLine(t); const n = drawer.querySelector("#note"); if (n) n.value = t.tick.note; return; }
  if (t.rest && !t.rest.some(r => r.late.some(x => freshCall(x.lastCall)))) { toast("No call logged yet: log each one here first."); return openLine(t); }
  busyApp(true);
  try {
    const r = await call("/actions", { kind: "task", ref: t.tick.ref, decision: "approve", note: "" });
    refresh(() => toast(`${t.title}: done, saved in History.`, r && r.uid ? ["Undo", () => post("/actions/" + encodeURIComponent(r.uid) + "/undo", { note: "Undone right after the tick" }, () => toast("Unticked; the line is open again."))] : null));
  } catch (e) { busyApp(false); if (e.status === 401) return signOut("Signed out: the API no longer accepts this user."); toast(e.message); }
}
/* A KPI's chip: the hour of its first open line on the list; the next line of the day in red. */
const kpiChip = (T, keys) => { const mine = T.filter(t => keys.some(k => t.key.includes(k))), open = mine.filter(t => !t.done), next = T.find(t => !t.done);
  if (!mine.length) return ["ok", "OK"]; if (!open.length) return ["ok", "Done"];
  return open[0] === next ? ["act", "Next, " + open[0].time] : ["at", open[0].time]; };
const kpiS = (go_, l, v, small, c, st, tag) => `<button class="kpi" data-go="${go_}"><div class="l"><span>${l}</span><span class="kst ${st[0]}">${st[1]}</span></div><div class="v">${v}${small ? `<small>${small}</small>` : ""}</div><div class="c">${c}</div>${tag && KEEP.how ? `<div class="ktag">${tag}</div>` : ""}</button>`;
function renderToday() {
  const F = dayFacts(), T = todayTasks(F), DAY = dayName(NEXTWORK), all = items(), how = !!KEEP.how;
  const doneN = T.filter(t => t.done).length, total = WAVE.orders.length;
  const humT = T.filter(t => t.hum && !t.done), firstHum = humT.filter(t => t.hum.deadline || t.hum.firstThing)[0];
  const B = D.backtest, sp = supRows().filter(s => s.delivered > 0), worstSup = sp.slice().sort((a, b) => a.com - b.com)[0], mostLate = sp.slice().sort((a, b) => b.lateNow - a.lateNow)[0];
  const so = supOnTime(), nr = shelfOn(NEXTWORK), humAct = humT.filter(t => t.hum.spell.riskLevel === "Critical");
  /* One sentence with the day's numbers, the same ones as in the list below. */
  /* While orders wait: how many, for what, whom to call and how likely it comes; then what is ready. */
  const humTxt = firstHum ? ` The ${esc(ZSHORT[firstHum.hum.spell.zoneCode].toLowerCase())} turns humid ${firstHum.hum.firstThing ? "before you open" : "by " + hourOf(firstHum.hum.deadline)}.` : "";
  const enough = F.waitItems.length === 1 ? (WAVE.enough || []).find(e => e.item === F.waitItems[0]) : null, sure = p => p >= 0.99 ? "over 99%" : pct(p), AP = B.nextWorkingDay && B.nextWorkingDay.anyOfPart;
  const callTxt = () => {
    const x = F.first && F.arrW.find(a => a.shipment === F.first.shipment);
    const any = enough && F.arrW.every(a => a.units >= F.need);
    return (x ? `Call ${esc(sup(x.supplier))} first: its delivery is ${plural(F.first.daysLate, "day", "days")} late and brings ${n0(x.units)}. ` : "") +
      (F.arrShip.length > 1 ? `${n0(F.arrShip.length)} deliveries carry ${F.waitItems.length > 1 ? "them" : "this part"}${any ? " and any one is enough" : ""}` : "One delivery carries them") +
      (enough && !F.arrShip.some(isHere) ? (enough.chance >= 0.99 && any && AP ? `: almost sure that one is here by ${DAY}. In ${n0(AP.questions)} past cases with several trucks, ${AP.cameTrue >= 1 ? "one always came" : `one came in ${n0(AP.cameTrue * AP.questions)}`}.`
        : `: ${sure(enough.chance)} chance ${any ? "that one is" : "they are"} here by ${DAY}.`) : ".");
  };
  const headline = F.wait.length
    ? `<b>${F.wait.length} of ${total} store orders wait for ${n0(F.need)} ${esc(F.waitItems.map(part).join(", "))}.</b> ` + (F.onArr.length ? callTxt() : `No delivery brings them by ${DAY}.`) +
      (F.onArr.length && F.wait.length > F.onArr.length ? ` ${F.wait.length - F.onArr.length} of them wait for stock no delivery brings by ${DAY}.` : "") + ` The other ${F.ready} can ship ${DAY}.${humTxt}`
    : `<b>${F.ready} of ${total} store orders can ship ${DAY}.</b> ` + (F.here.length ? `${F.here.length} of them with deliveries already at the dock. ` : "") + `Every order due is covered.${humTxt}`;
  /* The same shortage is an issue in SCO, with options to choose from. */
  const si = shortItem(), shortBtn = si ? ` <button class="inl" id="shortgo">${si.done ? "You chose: " + esc(si.done.name) : "Compare the options in SCO"}</button>`
    : F.wait.length && M.issues.some(i => i.uid.startsWith("BO-WAIT-") && i.status !== "closed") ? ` <button class="inl" id="shortre" title="After an undo SCO analyses the issue again, about a minute">SCO is preparing the options: check again</button>` : "";
  /* The season ahead and how far to trust it: what the simulation adds to the day's counts. */
  const bc = S.buyCheck, N = B.nextWorkingDay, all0 = sum(D.orders, o => o.baskets) + S.planBaskets;
  const ahead = bc && N ? `<p class="ahead"><span><b>The season ahead:</b> ${n0(bc.now.basketsOnTime)} of ${n0(all0)} baskets would ship on time as things are, ${n0(bc.withBuys.basketsOnTime)} with the purchases suggested this morning.</span> <span><b>Can you trust it?</b> On ${N.cutoffs} past mornings we asked the same of every part on the road, overdue trucks included: at least one of its deliveries was here ${N.days === 1 ? "the next day" : N.days + " days later"} in ${n0(N.anyOfPart.cameTrue * N.anyOfPart.questions)} of ${n0(N.anyOfPart.questions)} cases. One delivery alone, given 90% or more, came ${pct(N.sure.cameTrue)} of the time. <button class="inl" data-go="accuracy">See the proof</button></span></p>` : "";
  const row = t => { const d = t.done, red = !d && t.time < "09:00";
    return `<div class="task${d ? " done" : ""}" data-t="${esc(t.key)}"><span class="tm${red ? " red" : ""}">${t.time}</span>
      <button class="tick" data-tick aria-label="${d ? "Done" : esc(t.tickLabel || "Mark done")}" title="${d ? "Done" : esc(t.tickLabel || "Mark done")}"${!CAN || (d && !d.a) ? " disabled" : ""}>${d ? '<svg viewBox="0 0 16 16"><path d="M3 8.5l3 3 7-7"/></svg>' : ""}</button>
      <div class="tb"><div class="t">${esc(t.title)}</div><div class="s">${d ? doneTxt(d) : t.sub}</div>${!d && t.effect ? `<div class="eff">${esc(t.effect)}</div>` : ""}${how ? `<div class="tech">${t.tech.map(x => `<span>${esc(x)}</span>`).join("")}</div>` : ""}</div>
      <div class="rowacts">${!d && t.tickLabel ? `<button class="btn pri sm" data-tick${DIS}>${esc(t.tickLabel)}</button>` : ""}<button class="btn sm" data-open>${d ? "See" : "Open"}</button></div></div>`; };
  /* Buyer work, folded away: purchases, asks to deliver sooner, cuts, promises at risk. */
  const appr = all.filter(i => i.group === "sup" || i.group === "ord"), apprOpen = appr.filter(i => !i.done);
  const cnt = (k, one, many) => { const n = apprOpen.filter(i => i.kind === k).length; return n ? `${n} ${n > 1 ? many : one}` : ""; };
  const apprSum = [cnt("buy", "purchase", "purchases"), cnt("expedite", "ask to deliver sooner", "asks to deliver sooner"), (r => r ? `${r.posts.length} purchase line${r.posts.length > 1 ? "s" : ""} to cut` : "")(apprOpen.find(i => i.kind === "reduce")), cnt("order", "promised order at risk", "promised orders at risk")].filter(Boolean).join(", ");
  const arow = it => { const d = it.done; return `<div class="row" data-k="${esc(it.key)}">${icon(it.icon, d ? "good" : it.tone)}
    <div><div class="t">${esc(it.title)}</div><div class="s">${esc(it.sub)}</div></div>
    <div class="impact"><b>${esc(it.impact)}</b><span>${esc(it.impactL)}</span></div>
    <div class="rowacts">${d ? chip(d.status === "rejected" ? "info" : "good", d.status === "rejected" ? "Rejected" : "Approved") : it.kind === "order" ? `<button class="btn sm" data-ok>Open</button>` : `<button class="btn sm">Why</button><button class="btn pri sm" data-ok${DIS}>${it.rowLabel || it.okLabel}</button>`}</div></div>`; };
  const week = workWeek().map(d => {
    const inb = d === NEXTWORK ? F.dock.length : INB.filter(x => dueOf(x) === d).length;
    const exp = d === NEXTWORK ? M.lots.filter(l => l.units > 0 && String(l.expires || "").slice(0, 10) >= AS && String(l.expires || "").slice(0, 10) <= d).length : M.lots.filter(l => String(l.expires || "").slice(0, 10) === d).length;
    const ords = d === NEXTWORK ? WAVE.orders : D.orders.filter(o => o.due === d), hs = D.spells.filter(s => String(s.startHour).slice(0, 10) <= d && String(s.endHour).slice(0, 10) >= d);
    const hc = hs.filter(s => s.riskLevel === "Critical"), inFc = M.humidityHours.some(h => h.hour.slice(0, 10) === d);
    return `<div class="wd${d === NEXTWORK ? " on" : ""}"><b>${DOW[dt(d).getDay()]} ${dt(d).getDate()}</b><span>${ords.length} orders${d === NEXTWORK ? `, ${F.lateAll} past due` : ""}</span><span>${plural(inb, "delivery", "deliveries")}${d === NEXTWORK ? (h => h >= inb && inb ? ", all here" : (inb > F.dueMon.length ? `, ${inb - F.dueMon.length} expected earlier` : "") + (h ? `, ${h} here` : ""))(dockCount(F).nHere) : ""}</span><span>${plural(exp, "lot expires", "lots expire")}${d === NEXTWORK ? " by then" : ""}</span><span>${!inFc ? "after the 7 days checked" : hc.length ? "humid: " + hc.map(s => ZSHORT[s.zoneCode].toLowerCase()).join(", ") : hs.length ? "humid, under limits" : "dry"}</span></div>`;
  }).join("");
  main.innerHTML = head(`${DAY}, ${fd(NEXTWORK)}`, `Your list for the day. Figures from the run of ${fdw(AS)}, counted to ${DAY}.`,
    `<div class="pmenu"><button class="btn pri printbtn" id="printDay" aria-haspopup="true" aria-expanded="false"><svg viewBox="0 0 24 24" aria-hidden="true">${IC.print}</svg>Print the day's list</button><div class="pop" id="printPop" hidden><button data-print="short"><b>Short</b><span>One line per job, a box to tick. One page.</span></button><button data-print="full"><b>Detailed</b><span>Each job with its deliveries, lots, calls and decisions, and room to write.</span></button></div></div>`) + (CAN ? "" : `<div class="ro">Signed in as a viewer: every screen reads, nothing can be ticked or saved.</div>`) + `
    ${(o => o.length ? `<div class="feed others">${icon("history", "warn")}<div><b>This demo is shared:</b> ${plural(o.length, "decision was", "decisions were")} made in another browser or tab, by someone else or by you (${(k => Object.entries(k).map(([n, c]) => plural(c, ...n.split("|"))).join(", "))(o.reduce((m, d) => { const a = d.a, n = a.kind === "task" ? (/\|receive/.test(a.ref || "") ? ["delivery received", "deliveries received"] : ["list line ticked", "list lines ticked"]) : a.kind === "humidity" ? (/^Move /.test(((D.spells.find(x => x.uid === a.ref) || {}).action) || "") ? ["humid zone with lots moved", "humid zones with lots moved"] : ["humid zone checked", "humid zones checked"]) : ({ discard: ["lot written off", "lots written off"], chase: ["supplier call", "supplier calls"], buy: ["purchase", "purchases"], reduce: ["cut", "cuts"], expedite: ["rush request", "rush requests"] })[a.kind] || [a.kind, a.kind]; const k = n.join("|"); m[k] = (m[k] || 0) + 1; return m; }, {}))}; the latest at ${esc(o.map(d => d.at).sort().pop())}), so the numbers may differ from a fresh start. <button class="inl" id="reset2">Start the demo day over</button></div></div>` : "")((m => Object.values(decisions).filter(d => d.a && !m.includes(d.uid)))(mineGet()))}
    <section class="panel mb headline"><p>${headline}${shortBtn}</p>${ahead}</section>
    <div class="dashl"><span><b>Warehouse dashboard</b>${how ? " (Task 4)" : ""}</span><span class="dl"><button class="inl" id="scoprev">See the SCO dashboard</button><a class="inl" href="${DASHBOARD}" target="_blank" rel="noopener" title="Opens SCO analytics in a new tab; SCO asks you to sign in as sam once">Open it in SCO</a></span>
      ${(rv => `<details class="rvd"${KEEP.rvOpen ? " open" : ""}><summary>Revenue by basket, shipped and open orders: <b>${usdk(sum(rv, r => r.v))}</b> <span class="note">${rv.length ? `top: ${esc(rv[0].n)}, ${usdk(rv[0].v)}. ` : ""}${KEEP.rvOpen ? "Hide" : "Show"} the ${rv.length} baskets</span></summary><button class="rvgrid" data-go="orders:revenue">${rv.map(r => `<span class="rb" title="${esc(r.n)}: ${usdk(r.s)} shipped, ${usdk(r.o)} open"><span class="nm">${esc(r.n)}</span><i style="width:${Math.max(3, Math.round(r.v / rv[0].v * 100))}%"></i><b>${usdk(r.v)}</b></span>`).join("")}</button></details>`)(M.revenue.map(r => ({ n: prod(r.product), v: r.closed + r.open, s: r.closed, o: r.open })).sort((a, b) => b.v - a.v))}</div>
    <div id="wkpis"><div class="kpis k5">
      ${kpiS("suppliers", "Supplier deliveries on time", pct(so), "vs promise", worstSup ? `Lowest vs promise: ${esc(worstSup.name)}, ${pct(worstSup.com)}${mostLate && mostLate.lateNow && mostLate.id !== worstSup.id ? `. Most late now: ${esc(mostLate.name)}, ${mostLate.lateNow}` : ""}` : "No delivery yet", kpiChip(T, ["call:", "|calls"]), "Task 1, same as the SCO KPI")}
      ${kpiS("orders:wait", `Store orders ready for ${DAY}`, `${F.ready}<small>of ${total}</small>`, "", F.wait.length ? `${F.wait.length} wait for ${esc(F.waitItems.map(part).join(", ") || "stock")}` : "None waits for stock", kpiChip(T, ["|receive", "call:", "|pick"]), "Picked by the Task 2 lot rule")}
      ${kpiS("expiry", "Expiring stock, not store-ready", pct(nr.share), "of units", `${n0(F.expBy.length + F.kits.length)} lots: ${decisions["task:" + taskRef("expired")] ? `${F.expBy.length} pulled` : `${F.expBy.length} to pull${(d => d && d.done && D.shelf.discardNow.length ? ` (${D.shelf.discardNow.length} written off)` : "")(items().find(i => i.key === "discard:all"))}`}, ${F.kits.length} to the kit bench; ${usdk(nr.expiredValue + nr.under21Value)} of stock at cost`, kpiChip(T, ["expired", "|kits"]), "Task 4, % expiring")}
      ${kpiS("humidity", `Humid zones to act on ${DAY}`, n0(humAct.length), "", (humAct.length ? `first ${humAct[0].time}. ` : `none before ${DAY} night. `) + `${D.spells.length} spells in 7 days, each an SCO issue`, kpiChip(T, ["humz:"]), "Task 3, SCO issues")}
      ${kpiS("orders", "Store orders past due", n0(F.lateAll), `of ${total}`, `due before ${DAY}. ${S.alreadyLate} of them were already late on ${DOW[dt(AS).getDay()]}, the count of the SCO KPI`, kpiChip(T, ["|pick"]), "Task 4, late orders")}
    </div></div>
    <section class="panel mb" id="tlist"><div class="ph"><div><h2>Today's list</h2><div class="sub">In the order of the day. Start opens the first open line, and each one leads to the next by the hour. Each line says what its tick writes.</div></div>
      <div class="progress"><span class="note tn">${doneN} of ${T.length} done</span><div class="meter"><b style="width:${T.length ? doneN / T.length * 100 : 0}%;background:var(--good)"></b></div>${(t => t ? `<button class="btn pri sm" id="start" title="${esc(t.time + " " + t.title)}">${doneN ? "Continue" : "Start"} at ${t.time}</button>` : "")(T.find(t => !t.done))}
      <label class="howsw"><input type="checkbox" id="how"${how ? " checked" : ""}> Show how it works</label></div></div>
      ${how ? explain(`Each line names the SCO tables, issues and API behind it. Ticking writes through the Basket Odds API: humidity closes its SCO issue, a call sets the delivery's ETA in SCO, a write-off and every other tick go to the audit trail in History. The chances behind the list were checked on ${B.cutoffs} past mornings: ${pct(B.skill)} better than a plain guess (Proof).`) : ""}
      <div class="tasks">${T.map(row).join("")}</div>
      ${appr.length ? `<details class="appr"${KEEP.apprOpen ? " open" : ""}><summary><b>Purchase decisions (10:00)</b> <span>${apprSum ? esc(apprSum) : "all decided"}</span></summary><div class="inbox">${appr.map(arow).join("")}</div></details>` : ""}
    </section>
    <section class="panel" id="week"><div class="ph"><div><h2>The week</h2></div></div><div class="weekl wstrip">${week}</div></section>`;
  main.querySelectorAll(".task").forEach(r => r.onclick = e => {
    const t = T.find(x => x.key === r.dataset.t); if (!t) return;
    if (e.target.closest("[data-tick]")) { if (!t.done) tickTask(t); else if (t.done.a) openLine(t); return; }
    openLine(t);
  });
  const st = main.querySelector("#start"); if (st) st.onclick = () => openLine(T.find(t => !t.done));
  main.querySelectorAll(".appr .row[data-k]").forEach(r => r.onclick = e => {
    const it = all.find(i => i.key === r.dataset.k);
    if (e.target.closest("[data-ok]") && it.kind !== "order") { decide([it], "approve", "", false); return; }
    KEEP.walk = { key: "appr", time: "10:00", item: it.key }; openItem(it);
  });
  const ap = main.querySelector(".appr"); if (ap) ap.ontoggle = () => { KEEP.apprOpen = ap.open; };
  const rvd = main.querySelector(".rvd"); if (rvd) rvd.ontoggle = () => { KEEP.rvOpen = rvd.open; const n = rvd.querySelector("summary .note"); if (n) n.textContent = n.textContent.replace(/(Show|Hide) the/, (rvd.open ? "Hide" : "Show") + " the"); };
  main.querySelector("#how").onchange = e => { KEEP.how = e.target.checked; render(); };
  const r2 = main.querySelector("#reset2"); if (r2) r2.onclick = () => $id("resetday").click();
  const spv = main.querySelector("#scoprev"); if (spv) spv.onclick = () => openDash(S, F, DAY);
  const sg = main.querySelector("#shortgo"); if (sg) sg.onclick = () => openItem(si);
  const sr = main.querySelector("#shortre"); if (sr) sr.onclick = () => { busyApp(true); refresh(); };
  const pb = main.querySelector("#printDay"), pop = main.querySelector("#printPop");
  pb.onclick = e => { e.stopPropagation(); pop.hidden = !pop.hidden; pb.setAttribute("aria-expanded", String(!pop.hidden)); if (!pop.hidden) setTimeout(() => document.addEventListener("click", () => { pop.hidden = true; pb.setAttribute("aria-expanded", "false"); }, { once: true })); };
  pop.querySelectorAll("[data-print]").forEach(b => b.onclick = () => { pop.hidden = true; printDay(T, F, b.dataset.print === "full"); });
}
/* Task 4, live: the dashboard saved in the SCO analytics, each widget with the query of its saved
   pivot run now by the API (GET /dashboard). Same widgets and numbers as SCO, not a picture. */
const dashFmt = (col, v) => v === null || v === "" ? "-" : /on time/i.test(col) ? pct1(v) : /value/i.test(col) ? usdk(v) : n0(v);
function dashWidget(w) {
  if (w.error) return `<section class="dw"><h4>${esc(w.title)}</h4><p class="note">${esc(w.error)}</p></section>`;
  const max = w.columns.map((c, i) => Math.max(...w.rows.map(r => +r.cells[i] || 0), 0) || 1);
  const stacked = /Stacked/.test(w.chart), tot = r => r.cells.reduce((a, v) => a + (+v || 0), 0), top = Math.max(...w.rows.map(tot), 1);
  const body = w.rows.map(r => stacked
    ? `<tr><th>${esc(r.label)}</th><td><span class="dstk">${r.cells.map((v, i) => `<i class="s${i}" style="width:${(100 * (+v || 0) / top).toFixed(1)}%" title="${esc(w.columns[i])}: ${dashFmt(w.columns[i], v)}"></i>`).join("")}</span></td><td class="n">${r.cells.map((v, i) => dashFmt(w.columns[i], v)).join(" / ")}</td></tr>`
    : `<tr><th>${esc(r.label)}</th>${r.cells.map((v, i) => `<td class="n"><span class="dbar" style="width:${(100 * (+v || 0) / max[i]).toFixed(1)}%"></span><b>${dashFmt(w.columns[i], v)}</b></td>`).join("")}</tr>`).join("");
  const head = stacked ? `<tr><th></th><th colspan="2">${w.columns.map((c, i) => `<span class="key s${i}"></span>${esc(c)}`).join(" ")}</th></tr>` : `<tr><th></th>${w.columns.map(c => `<th class="n">${esc(c)}</th>`).join("")}</tr>`;
  return `<section class="dw"><h4>${esc(w.title)}</h4><table class="dtab"><thead>${head}</thead><tbody>${body}</tbody></table><p class="mdx" title="${esc(w.mdx)}">Cube ${esc(w.cube)}, the query of the saved pivot</p></section>`;
}
async function openDash(S, F, DAY) {
  openDrawer(`${dhead(chip("info", "IRIS BI in SCO"), "The Basket Odds dashboard in SCO", "Loading the six widgets from SCO")}<div class="db"><p class="note"><i class="spin xs"></i> Running the queries of the saved pivots</p></div>`);
  let d;
  try { d = await call("/dashboard"); } catch (e) { drawer.querySelector(".db").innerHTML = `<p class="note">${esc(e.message)}</p>`; return; }
  openDrawer(`${dhead(chip("info", "IRIS BI in SCO, live"), d.title, "The dashboard saved in the SCO analytics: each widget runs the query of its saved pivot now, on the cubes of the run of " + fdw(AS) + ".")}
    <div class="db"><div class="dgrid">${d.widgets.map(dashWidget).join("")}</div>
    <p class="note">SCO counts on the data day: its "Late" are the ${S.alreadyLate} orders already late on ${fdw(AS)}. Today counts to the shipping day: ${F.lateAll} past due by ${DAY}. <a href="${esc(d.openInSco)}" target="_blank" rel="noopener">Open it in SCO</a>: the same dashboard in the SCO User Portal, which asks you to sign in as sam once.</p></div>`);
}
/* The list on paper, with boxes to tick by hand. Short: one line per job. Detailed: each job
   with what to handle (deliveries, lots, calls, decisions) and room to write on the floor. */
/* A window to print; if the browser blocks it, a hidden frame in this page prints instead. */
const printWin = () => window.open("", "_blank") || (() => { const f = document.createElement("iframe"); f.style.cssText = "position:fixed;right:0;bottom:0;width:0;height:0;border:0"; document.body.appendChild(f); setTimeout(() => f.remove(), 120000); return f.contentWindow; })();
function printDay(T, F, detailed) {
  const w = printWin();
  const txt = h => String(h).replace(/<[^>]+>/g, ""), DAY = dayName(NEXTWORK), BOX = '<span class="b"></span>';
  const tbl = (head, rows, nobox) => rows.length ? `<table><thead><tr>${nobox ? "" : "<th></th>"}${head.map(h => `<th>${esc(h)}</th>`).join("")}</tr></thead><tbody>${rows.map(r => `<tr>${nobox ? "" : `<td class="c">${BOX}</td>`}${r.map((c, i) => `<td${typeof c === "number" ? ' class="r"' : ""}>${esc(typeof c === "number" ? n0(c) : c)}</td>`).join("")}</tr>`).join("")}</tbody></table>` : "";
  const fdp = d => String(d).slice(0, 4) === AS.slice(0, 4) ? fd(d) : fdy(d), ZO = { Dock: 0, Perimeter: 1, Core: 2 }, wh = l => ZSHORT[l.zone] || lotZone(l.lot);
  // Lots by zone, then expiry: the order of a walk through the warehouse.
  const lotRows = ls => ls.slice().sort((a, b) => ((ZO[wh(a)] ?? 3) - (ZO[wh(b)] ?? 3)) || String(a.expires).localeCompare(String(b.expires))).map(l => [wh(l), part(l.item), fdp(l.expires), +l.units, short(l.lot)]);
  const LH = ex => ["Where", "Item", ex || "Expires", "Units", "Lot"];
  const write = label => `<div class="w">${label}<span></span></div>`;
  const ship = x => [sup(x.supplier), shipPOs(x) || "shipment " + short(x.shipment), shipWhat(x), +shipUnits(x), x.daysLate ? `committed ${fd(x.committed)}, ${x.daysLate} d late` : (x.eta || x.committed) < AS ? `expected ${fd(x.eta || x.committed)}, not here` : "expected " + fd(x.eta || x.committed)];
  const detail = t => {
    const k = t.key;
    if (/\|receive$/.test(k)) { const need = new Set(F.arrW.map(a => a.shipment)); return tbl(["Supplier", "Purchase order", "What", "Units", "Status", "For"], F.dock.map(x => [...ship(x), need.has(x.shipment) ? "waiting orders" : ""])) + `<p class="n">Not here at the end of the day: call the supplier and write the new day.</p>`; }
    if (/\|pick$/.test(k)) return tbl(["Where", "Item", "Lot", "Expires", "Take"], ["Dock", "Perimeter", "Core", "Not placed"].flatMap(z => waveRows().filter(r => r.where === z)).map(r => [r.where, r.item, (r.fresh ? r.lot : short(r.lot)), r.expires ? fdp(r.expires) : "-", +r.take])) + `<p class="n">${F.okLate} past due go first. One sheet per store order: Pick list, Print sheets.${F.wait.length ? ` ${F.wait.length} orders wait for ${F.waitItems.map(part).join(", ")}.` : ""}</p>`;
    if (t.hum) { const ls = t.hum.lots || [], move = /^Move /.test(t.hum.title);
      if (move) return tbl(LH(), lotRows(ls)) + write("Moved to the core racks at") + write("Note");
      const by = Object.values(ls.reduce((m, l) => { const r = m[l.item] || (m[l.item] = { item: l.item, n: 0, u: 0 }); r.n++; r.u += l.units; return m; }, {})).sort((a, b) => b.u - a.u);
      return tbl(["Item in the zone", "Lots", "Units"], by.map(r => [part(r.item), r.n, r.u]), true) + write("Dehumidifier on at") + write("Doors closed at") + write("Humidity read") + write("Note"); }
    if (/^call:/.test(k) && F.first) { const x = F.first; return tbl(["Supplier", "Purchase order", "What", "Units", "Status"], [ship(x)]) + `<p class="n">Ask for the day it arrives. It brings the ${F.waitItems.map(part).join(", ")} that ${F.wait.length} store orders wait for.</p>` + write("New day they gave") + write("What they said"); }
    if (/\|calls$/.test(k)) return (t.rest || []).map(r => `<h3>${esc(r.s.name)}</h3>${tbl(["Purchase order", "What", "Units", "Committed", "Late by " + DOW[dt(NEXTWORK).getDay()], "New day"], r.late.map(x => [shipPOs(x) || "shipment " + short(x.shipment), shipWhat(x), +shipUnits(x), fd(x.committed), x.daysLate + " d", ""]))}`).join("");
    if (k === "appr") return tbl(["Decision", "Effect", "Approve or reject"], items().filter(i => (i.group === "sup" || i.group === "ord") && !i.done).map(i => [i.title, `${i.impact} ${i.impactL}`, ""]));
    if (/expired$/.test(k)) { const now = D.shelf.discardNow.map(x => ({ ...x, zone: (LOT[x.lot] || {}).zone })), nl = new Set(now.map(x => x.lot)), later = F.expBy.filter(l => !nl.has(l.lot));
      return (now.length ? `<h3>Already expired: write off</h3>${tbl(LH("Expired"), lotRows(now))}` : "") + (later.length ? `<h3>Expire by ${DAY} morning: pull</h3>${tbl(LH(), lotRows(later))}` : ""); }
    if (/\|kits$/.test(k)) return tbl(LH(), lotRows(F.kits));
    return "";
  };
  const css = `body{font:13.5px system-ui,sans-serif;margin:24px;color:#111}h1{font-size:20px;margin:0 0 4px}h3{font-size:13px;margin:10px 0 4px}p{margin:0 0 14px;color:#555}.t{display:grid;grid-template-columns:52px 22px 1fr;gap:10px;padding:10px 0;border-bottom:1px solid #bbb;break-inside:avoid}.b{display:inline-block;width:14px;height:14px;border:1.5px solid #333;border-radius:3px}.t>.b{width:16px;height:16px;margin-top:2px}.s{color:#444;font-size:12.5px;margin-top:2px}table{border-collapse:collapse;width:100%;margin:8px 0 4px;font-size:12px}th,td{border:1px solid #aaa;padding:4px 6px;text-align:left;vertical-align:top}th{background:#f2f2f2}td.r{text-align:right}td.c{width:16px}.n{font-size:12px;color:#333;margin:4px 0}.w{display:flex;gap:8px;font-size:12px;margin:8px 0 2px}.w span{flex:1;border-bottom:1px solid #555}${detailed ? ".t{break-inside:auto}" : ""}`;
  w.document.write(`<!DOCTYPE html><html><head><title>${esc(DAY)} ${esc(NEXTWORK)}${detailed ? " detailed" : ""}</title><style>${css}</style></head><body><h1>${esc(DAY)}, ${esc(fd(NEXTWORK))}</h1><p>${detailed ? "Detailed list" : "The day's list"}, from the data of ${esc(fdw(AS))}. Basket Odds.</p>${T.map(t => `<div class="t"><b>${t.time}</b><div class="b">${t.done ? "&#10003;" : ""}</div><div><b>${esc(t.title)}</b><div class="s">${txt(t.sub)}</div>${detailed && !t.done ? detail(t) : ""}</div></div>`).join("")}</body></html>`);
  w.document.close(); w.focus(); w.print();
}
/* The expiry days a delivery's lots will get, open to correct from the labels. Only a changed day is sent. */
const LIFE = Object.fromEntries(M.parts.map(p => [p.id, p.newLotDays || 0]));
const labelsHtml = x => { const ps = [...new Set(x.lines.map(l => l.item))], day = p => LIFE[p] ? addDays(NEXTWORK, LIFE[p]) : "";
  return `<details class="labels"><summary>Expires: ${ps.map(p => esc(part(p)) + " " + (LIFE[p] ? fd(day(p)) : "read the label")).join("; ")}</summary>${ps.map(p => `<label>${esc(part(p))}<input type="date" data-part="${esc(p)}" min="${addDays(NEXTWORK, 1)}" value="${day(p)}" data-was="${day(p)}"${DIS}></label>`).join("")}</details>`; };
const labelDays = el => { const out = {}; el.querySelectorAll(".labels input").forEach(i => { if (i.value && i.value !== i.dataset.was) out[i.dataset.part] = i.value; }); return out; };
const gotTxt = r => (String((r || {}).effect || "").match(/Received in SCO:.*/) || ["Saved in History."])[0];
/* The dock: what is due, the deliveries the waiting orders need first. */
function dockDrawer(F) {
  const need = new Set(F.arrW.map(a => a.shipment)), d = decisions["task:" + taskRef("receive")];
  openDrawer(`${dhead(chip(F.arrW.length ? "warn" : "info", (c => [...c.parts, c.nHere ? c.nHere + " here" : ""].filter(Boolean).join(", ") || "All here")(dockCount(F))), "Receive at the dock", F.arrW.length ? `${F.arrW.length} of them bring the ${F.waitItems.map(part).join(", ")} that ${F.wait.length} store orders wait for.` : "")}
    <div class="db">${explain("<b>Here</b> receives the delivery in SCO: it shows as delivered, its lines become stock lots and the waiting orders join the pick list. A new lot gets the usual life of its item; change the expiry day first if the label says otherwise. The season's figures count it from the next morning's run. One that does not come: open it and log the call, the new day goes to the delivery in SCO. <b>Late</b> means past the day the supplier committed to, as in the on-time KPI; a delivery past its expected day but not its committed day is not late yet." + (n => n ? ` ${plural(n, "other delivery is", "other deliveries are")} past the expected day too, with nothing this list waits for: see Late deliveries.` : "")(INB.filter(x => !x.here && dueOf(x) < NEXTWORK && !F.dock.some(d => d.shipment === x.shipment)).length))}
    <div class="inbox">${F.dock.map(x => (rc => `<div class="row dockrow" data-ship="${esc(x.shipment)}">${icon("truck", need.has(x.shipment) ? "warn" : "info")}<div><div class="t">${esc(sup(x.supplier))}: ${esc(shipWhat(x))}</div><div class="s">${need.has(x.shipment) ? "<b>Needed for the waiting orders.</b> " : ""}${esc(shipPOs(x) || "shipment " + short(x.shipment))}, ${n0(shipUnits(x))} units, ${rc ? `committed ${fd(x.committed)}, received` : x.daysLate ? `committed ${fd(x.committed)}, not here` : (x.eta || x.committed) < AS ? `expected ${fd(x.eta || x.committed)}, not here; committed ${fd(x.committed)}` : "expected " + fd(x.eta || x.committed)}${x.lastCall ? ". Called" + (x.lastCall.eta ? ", new ETA " + fd(x.lastCall.eta) : "") : ""}</div>${rc ? (x.newLots || []).length ? `<div class="s">In SCO's stock: ${x.newLots.map(l => `${n0(l.units)} ${esc(part(l.item))}, expires ${fd(l.expires)}`).join("; ")}</div>` : "" : d ? "" : labelsHtml(x)}</div><div class="impact"><b>${rc ? DOW[dt(NEXTWORK).getDay()] : x.daysLate ? x.daysLate + " d" : fd(x.eta || x.committed)}</b><span>${rc ? "received" : x.daysLate ? "late by " + DOW[dt(NEXTWORK).getDay()] : (x.eta || x.committed) < AS ? "expected, not here" : "expected"}</span></div>${(r => r && r.uid ? `<button class="chip good rcvd" data-unrcv="${esc(r.uid)}" title="Not here after all? Click to undo: SCO takes its lots out of stock"${DIS}>Here, ${esc(r.at)} <span class="note">undo</span></button>` : r ? chip("good", "Here, " + esc(r.at)) : d ? "" : `<button class="btn sm" data-rcv="${esc(x.shipment)}"${DIS}>Here</button>`)(rc)}</div>`)(x.one || x.here)).join("")}</div></div>
    <div class="df">${d ? `<div class="result">${doneTxt(d)}</div>` : `<div class="acts"><button class="btn pri" id="rcv"${DIS}>All here: receive ${n0(F.dock.filter(x => !x.here).length)} in SCO${andNext()}</button></div>`}</div>`, dr => {
    dr.querySelectorAll("[data-rcv]").forEach(b => b.onclick = e => { e.stopPropagation(); if (!CAN) return toast("Signed in as a viewer: reading only.");
      post("/actions", { kind: "task", ref: taskRef("receive:" + b.dataset.rcv), decision: "approve", note: "", expires: labelDays(b.closest("[data-ship]")) }, (app, r) => { toast(gotTxt(r)); app.openDock(); }); });
    dr.querySelectorAll(".labels").forEach(l => { l.onclick = e => e.stopPropagation(); });
    dr.querySelectorAll("[data-unrcv]").forEach(b => b.onclick = e => { e.stopPropagation(); if (!CAN) return toast("Signed in as a viewer: reading only.");
      post("/actions/" + encodeURIComponent(b.dataset.unrcv) + "/undo", { note: "Not at the dock after all" }, app => { toast("Receipt undone: its lots left SCO's stock and the delivery is awaited again."); app.openDock(); }); });
    dr.querySelectorAll("[data-ship]").forEach(n => n.onclick = () => inboundDrawer(SHIP[n.dataset.ship]));
    const r = dr.querySelector("#rcv"); if (r) r.onclick = () => { const open = F.dock.filter(x => !x.here); drawerBusy("Receiving in SCO", `${plural(open.length, "delivery", "deliveries")}, every line into stock`); post("/actions", { kind: "task", ref: taskRef("receive"), decision: "approve", shipments: open.map(x => x.shipment), expires: labelDays(dr), note: (t => t.length > 400 ? t.slice(0, 397) + "..." : t)(F.dock.filter(x => !x.here).map(x => `${sup(x.supplier)} ${shipPOs(x) || short(x.shipment)}`).join("; ")) }, (app, r) => toast("Dock done. " + gotTxt(r))); };
  });
}
/* Every supplier still to call, the one with the most late deliveries first (as on the list). */
function callsDrawer(rest) {
  const d = decisions["task:" + taskRef("calls")];
  openDrawer(`${dhead(chip("serious", sum(rest, r => r.late.length) + " more late"), "Calls to make", "Each one opens with the deliveries to ask about and the form to log what they say.")}
    <div class="db"><div class="inbox">${rest.map(r => { const called = r.late.filter(x => x.lastCall).length; return `<div class="row" data-sup="${esc(r.s.id)}">${icon("truck", called === r.late.length ? "good" : r.late[0].daysLate > 3 ? "crit" : "serious")}<div><div class="t">${esc(r.s.name)}: ${r.late.length}${lateNow().filter(x => x.supplier === r.s.id).length > r.late.length ? " more" : ""} late, up to ${lateTxt(r.late[0])}</div><div class="s">${esc(r.late.map(x => shipPOs(x) || "shipment " + short(x.shipment)).slice(0, 3).join(", "))}${r.late.length > 3 ? " and more" : ""}. ${pct(r.s.delivered ? r.s.onTimeCommitted / r.s.delivered : 0)} on time vs committed.</div></div><div class="impact"><b>${n0(r.s.lateBaskets)}</b><span>late baskets wait for its deliveries</span></div><div class="rowacts">${called ? chip(called === r.late.length ? "good" : "info", `${called} of ${r.late.length} called`) : ""}</div></div>`; }).join("")}</div></div>
    <div class="df">${d ? `<div class="result">${doneTxt(d)}</div>` : `<div class="acts"><button class="btn pri" id="cdone"${DIS}>Calls done: tick it off${andNext()}</button></div>`}</div>`, dr => {
    dr.querySelectorAll("[data-sup]").forEach(n => n.onclick = () => callDrawer(rest.find(r => r.s.id === n.dataset.sup)));
    const c = dr.querySelector("#cdone"); if (c) c.onclick = () => { drawerBusy("Saving", "Ticking off the calls"); post("/actions", { kind: "task", ref: taskRef("calls"), decision: "approve", note: "" }, () => toast("Calls: done. Logged in History.")); };
  });
}
/* Expired by the day: the lots already expired (a write-off, confirmed in its own drawer) and
   the ones that expire by the day's morning, to pull; one box for the pulling. */
function expiredDrawer(now, later, dis) {
  const d = decisions["task:" + taskRef("expired")], pending = dis && !dis.done, rows = l => [part(l.item), fd(l.expires), n0(l.units), ZSHORT[l.zone] || lotZone(l.lot), short(l.lot)];
  openDrawer(`${dhead(chip("warn", plural(now.length + later.length, "lot", "lots")), "Expired lots off the shelf", `Expired or expiring by ${fdw(NEXTWORK)} morning: none can ship.`)}
    <div class="db">${now.length ? `<div><h4>Already expired: ${now.length}, ${usdk(sum(now, x => x.value))} that SCO still counts</h4>${tableHtml({ head: ["Item", "Expired", "Units", "Where", "Lot"], rows: now.map(rows) })}<div class="note">${pending ? "Write them off first: SCO still counts them as stock." : "Written off: " + esc(doneTxt(dis.done).replace(/<[^>]+>/g, ""))}</div></div>` : ""}
    ${later.length ? `<div><h4>Expire by ${dayName(NEXTWORK)} morning: ${later.length}</h4>${tableHtml({ head: ["Item", "Expires", "Units", "Where", "Lot"], rows: later.slice().sort((a, b) => String(a.expires).localeCompare(String(b.expires))).map(rows) })}</div>` : ""}
    <div class="note">Find each lot by item and expiry date on the label.</div></div>
    <div class="df">${pending ? `<div class="acts"><button class="btn pri" id="wo"${DIS}>Write off the ${now.length} expired</button></div>` : d ? `<div class="result">${doneTxt(d)}</div>` : later.length ? `<div class="acts"><button class="btn pri" id="pull"${DIS}>Pulled: tick it off${andNext()}</button></div>` : ""}</div>`, dr => {
    const w = dr.querySelector("#wo"); if (w) w.onclick = () => openItem(dis);
    const p = dr.querySelector("#pull"); if (p) p.onclick = () => { drawerBusy("Saving", "Ticking off the expired lots"); post("/actions", { kind: "task", ref: taskRef("expired"), decision: "approve", note: "" }, () => toast("Expired lots pulled: done. Saved in History.")); };
  });
}
/* Lots under 21 days: the kit bench, by item, expiry, units and zone. */
function kitsDrawer(kits, expired) {
  const w = expired ? "expired" : "kits", d = decisions["task:" + taskRef(w)], rows = kits.slice().sort((a, b) => String(a.expires).localeCompare(String(b.expires)));
  openDrawer(`${dhead(chip("warn", plural(kits.length, "lot", "lots")), expired ? "Lots that expire by " + dayName(NEXTWORK) : "Short-dated lots to the kit bench", expired ? "Pull them off the shelf on the day." : `${WAVE.minDays} days or less left on ${fdw(NEXTWORK)}: no store takes them. Use them in kits or sell them.`)}
    <div class="db">${tableHtml({ head: ["Item", "Expires", "Units", "Where", "Lot"], rows: rows.map(x => [part(x.item), fd(x.expires), n0(x.units), ZSHORT[x.zone] || lotZone(x.lot), short(x.lot)]) })}<div class="note">${n0(sum(kits, x => x.units))} units. Find each lot by item and expiry date on the label.</div></div>
    <div class="df">${d ? `<div class="result">${doneTxt(d)}</div>` : `<div class="acts"><button class="btn pri" id="kdone"${DIS}>${expired ? "Pulled" : "Moved"}: tick it off${andNext()}</button></div>`}</div>`, dr => {
    const k = dr.querySelector("#kdone"); if (k) k.onclick = () => { drawerBusy("Saving", expired ? "Ticking off the expired lots" : "Ticking off the kit bench"); post("/actions", { kind: "task", ref: taskRef(w), decision: "approve", note: "" }, () => toast(`${expired ? "Expired lots pulled" : "Kit bench"}: done. Saved in History.`)); };
  });
}
/* The calls to one supplier: each late delivery opens with the form to log what they said. */
function callDrawer(r) {
  if (!r) return;
  if (KEEP.walk) KEEP.walk.sup = r.s.id;
  const next = r.late.find(x => !x.lastCall);
  openDrawer(`${dhead(chip(r.late[0].daysLate > 3 ? "crit" : "serious", r.late.length + " late"), "Call " + r.s.name, `${pct(r.s.delivered ? r.s.onTimeCommitted / r.s.delivered : 0)} on time vs committed. ${n0(r.s.lateBaskets)} late baskets wait for its deliveries, to ${fd(D.horizon)}.`)}
    <div class="db">${explain("Ask about each delivery below, oldest first, and log what they say. A new day goes to the delivery in SCO as its expected arrival; the committed day stays, so the on-time KPI keeps measuring the promise.")}
    <div class="inbox">${r.late.map(x => `<div class="row" data-ship="${esc(x.shipment)}">${icon("truck", x.lastCall ? "good" : x.daysLate > 3 ? "crit" : "serious")}<div><div class="t">${esc(shipWhat(x))}</div><div class="s">${esc(shipPOs(x) || "shipment " + short(x.shipment))}, committed ${fd(x.committed)}${x.lastCall ? `. Called ${when(x.lastCall.at)}${x.lastCall.eta ? ", new ETA " + fd(x.lastCall.eta) : ""}` : ""}</div></div><div class="impact"><b>${x.daysLate} d</b><span>late by ${DOW[dt(NEXTWORK).getDay()]}</span></div><div class="rowacts">${x.lastCall ? chip("good", "Called") : ""}</div></div>`).join("")}</div></div>
    <div class="df"><div class="acts">${next ? `<button class="btn pri" id="first"${DIS}>Log the next call</button>` : `<button class="btn" id="fin">${walkAt() ? "All called. Back to the calls" : "All called. Close"}</button>`}</div></div>`, dr => {
    dr.querySelectorAll("[data-ship]").forEach(n => n.onclick = () => inboundDrawer(SHIP[n.dataset.ship]));
    const f = dr.querySelector("#first"); if (f) f.onclick = () => inboundDrawer(next);
    const c = dr.querySelector("#fin"); if (c) c.onclick = () => { const w = walkAt(); if (w) openLine(w.line); else leaveDrawer(); };
  });
}
/* The pick list of the next shipping day (GET /board wave): what to pull, from where. */
/* What the orders take from the deliveries received today: Dock lines, with the lots SCO got. */
function dockRows() {
  const take = {}; WAVE.orders.forEach(o => (o.fromDock || []).forEach(x => { take[x.item] = (take[x.item] || 0) + x.units; }));
  return Object.keys(take).flatMap(it => { let left = take[it]; const out = [];
    NEWLOTS.filter(l => l.item === it).sort((a, b) => (a.expires < b.expires ? -1 : 1)).forEach(l => { const n = Math.min(left, l.units); if (n > 0) { out.push({ item: part(it) + ", new delivery", lot: l.lotNumber || l.lot, fresh: true, where: "Dock", expires: l.expires, take: n }); left -= n; } });
    return out; });
}
function waveRows() { return dockRows().concat(WAVE.parts.flatMap(p => p.lots.map(l => ({ item: part(p.item), lot: l.lot, where: ZSHORT[l.zone] || "Not placed", expires: l.expires, take: l.take })))); }
function waveDrawer() {
  const ok = waveOk(), wait = waveWait(), rows = waveRows(), d = decisions["task:" + taskRef("pick")];
  openDrawer(`${dhead(chip(wait.length ? "warn" : "good", "Ships " + fdw(WAVE.shipDay)), `Pick list: ${ok.length} store orders, ${n0(sum(ok, o => o.baskets))} baskets`, `${ok.filter(o => o.late).length} already late go first. ${wait.length ? wait.length + " wait for stock." : "Every order is covered."}`)}
    <div class="db">${explain(`${KEEP.how ? "Task 2's rule" : "The rule"} for the whole day: lots in stock, first expiry first, each still with ${WAVE.minDays} days of shelf life on ${fdw(WAVE.shipDay)}. An order gets lots only when it can ship whole, so a short order never holds stock another order could use.`)}
      <div><h4>Lots to pull (${rows.length})</h4>${tableHtml({ head: ["Item", "Take", "Where", "Lot", "Expires"], rows: rows.map(r => [r.item, n0(r.take), r.where, r.fresh ? r.lot : short(r.lot), r.expires ? fd(r.expires) : "-"]) })}</div>
      ${wait.length ? `<div><h4>Waiting for stock (${wait.length})</h4>${tableHtml({ head: ["Store", "Due", "Baskets", "Missing", "Ships"], rows: wait.map(o => [o.customer || short(o.id), fd(o.due), String(o.baskets), o.short.map(s => n0(s.units) + " " + part(s.item)).join(", "), o.onArrival ? "once the deliveries due by " + DOW[dt(WAVE.shipDay).getDay()] + " are received" : (ds => ds.some(d => !d) ? "nothing on order" : "after " + fd(ds.sort().slice(-1)[0]))(o.short.map(s => nextIn(s.item)))]) })}</div>` : ""}
      <div><h4>Orders on this list (${ok.length})</h4>${tableHtml({ head: ["Store", "Due", "Baskets", "Status"], rows: ok.map(o => [o.customer || short(o.id), fd(o.due), String(o.baskets), (o.late ? `Late since ${fd(o.due)}` : "Due " + dayName(WAVE.shipDay)) + (o.fromDock ? ", from the delivery received" : "")]) })}</div>
      <div class="note">Shipping is recorded in SCO, as a sales shipment; the next morning's run sees the stock go.</div></div>
    <div class="df">${d ? `<div class="result">${doneTxt(d)}</div>` : ""}<div class="acts"><button class="btn" id="wcsv">Download CSV</button><button class="btn" id="wsheets">Print one sheet per order</button><button class="btn${d ? " pri" : ""}" id="wprint">Print the pick list</button>${d ? "" : `<button class="btn pri" id="pdone"${DIS}>Picked: tick it off${andNext()}</button>`}</div></div>`, dr => {
    const pd = dr.querySelector("#pdone"); if (pd) pd.onclick = () => { drawerBusy("Saving", "Ticking off the pick list"); post("/actions", { kind: "task", ref: taskRef("pick"), decision: "approve", note: "" }, () => toast("Pick list: done. Saved in History.")); };
    dr.querySelector("#wsheets").onclick = () => {
      const w = printWin();
      w.document.write(`<!DOCTYPE html><html><head><title>Pick sheets ${esc(WAVE.shipDay)}</title><style>body{font:13px system-ui,sans-serif;margin:24px}section{page-break-after:always;margin-bottom:24px}table{border-collapse:collapse;width:100%}td,th{border:1px solid #999;padding:6px 8px;text-align:left}td.r{text-align:right}h2{font-size:17px;margin:0 0 4px}p{margin:0 0 10px;color:#555}</style></head><body>${ok.map(o => `<section><h2>${esc(o.customer || short(o.id))}: ${esc(plural(o.baskets, "basket", "baskets"))}</h2><p>Order ${esc(short(o.id))}, ${o.late ? "late since " + esc(fd(o.due)) + ", goes first" : "due " + esc(fdw(o.due))}. Ships ${esc(fdw(WAVE.shipDay))}.</p><table><thead><tr><th>Item</th><th>Where</th><th>Lot</th><th>Expires</th><th>Take</th><th>Picked</th></tr></thead><tbody>${(o.picks || []).map(k => `<tr><td>${esc(part(k.item))}</td><td>${esc(ZSHORT[k.zone] || "Not placed")}</td><td>${esc(short(k.lot))}</td><td>${esc(fdy(k.expires))}</td><td class="r">${n0(k.take)}</td><td></td></tr>`).join("")}</tbody></table></section>`).join("")}</body></html>`);
      w.document.close(); w.focus(); w.print();
    };
    dr.querySelector("#wcsv").onclick = () => csv({ noun: "pick list", cols: [{ key: "item", label: "Item" }, { key: "lot", label: "Lot" }, { key: "where", label: "Where" }, { key: "expires", label: "Expires" }, { key: "take", label: "Take" }] }, rows);
    dr.querySelector("#wprint").onclick = () => {
      const w = printWin();
      w.document.write(`<!DOCTYPE html><html><head><title>Pick list ${esc(WAVE.shipDay)}</title><style>body{font:13px system-ui,sans-serif;margin:24px}table{border-collapse:collapse;width:100%}td,th{border:1px solid #999;padding:6px 8px;text-align:left}td.r{text-align:right}h1{font-size:18px}</style></head><body><h1>Pick list, ${esc(fdw(WAVE.shipDay))}: ${ok.length} orders, ${n0(sum(ok, o => o.baskets))} baskets</h1><table><thead><tr><th>Where</th><th>Item</th><th>Lot</th><th>Expires</th><th>Take</th><th>Picked</th></tr></thead><tbody>${["Dock", "Perimeter", "Core", "Not placed"].flatMap(z => rows.filter(r => r.where === z)).concat(rows.filter(r => !["Dock", "Perimeter", "Core", "Not placed"].includes(r.where))).map(r => `<tr><td>${esc(r.where)}</td><td>${esc(r.item)}</td><td>${esc(short(r.lot))}</td><td>${esc(fdy(r.expires))}</td><td class="r">${n0(r.take)}</td><td></td></tr>`).join("")}</tbody></table></body></html>`);
      w.document.close(); w.focus(); w.print();
    };
  });
}
const cookies = M.limits.find(l => l.category === "Cookies") || M.limits[0];

/* ===== Promise an order (simulator) ===== */
function ring(v, tone, size) {
  const s = size || 96, r = s / 2 - 7, c = 2 * Math.PI * r, col = { good: "var(--good)", warn: "var(--warn)", crit: "var(--crit)", serious: "var(--serious)", info: "var(--ink3)" }[tone];
  return `<svg class="ring" style="width:${s}px;height:${s}px" viewBox="0 0 ${s} ${s}" role="img" aria-label="${pct(v || 0)} chance"><circle cx="${s / 2}" cy="${s / 2}" r="${r}" fill="none" stroke="var(--track)" stroke-width="9"/><circle cx="${s / 2}" cy="${s / 2}" r="${r}" fill="none" stroke="${col}" stroke-width="9" stroke-linecap="round" stroke-dasharray="${c * (v || 0)} ${c}" opacity="${v ? 1 : 0}" transform="rotate(-90 ${s / 2} ${s / 2})"/><text x="${s / 2}" y="${s / 2 + s / 14}" text-anchor="middle" font-size="${s / 4.6}" font-weight="700" fill="var(--ink)">${v == null ? "..." : pct(v)}</text></svg>`;
}
function renderSimulator() {
  if (sim.by < NEXTWORK) sim.by = NEXTWORK;
  const cur = tab.simulator || "sim";
  main.innerHTML = head("Promise an order", "Ask whether a store order can be promised by a day and what you have to buy for it. Promising checks it against every accepted order and writes it to SCO as a sales order, checked every morning.") +
    tabsHtml("simulator", [["sim", "Simulator"], ["orders", "Promised orders", promised.filter(o => o.status !== "cancelled").length]]) + (cur === "sim" ? `
    <div class="grid g-sim">
      <section class="panel"><div class="ph"><h2>The order</h2></div><div class="pb ctl">
        <label class="field">Basket<select id="sp">${BASKETS.map(p => `<option value="${p}">${esc(prod(p))}</option>`).join("")}</select></label>
        <label class="field">How many baskets<div class="stepq"><button type="button" data-q="-100" aria-label="100 fewer">-100</button><button type="button" data-q="-10" aria-label="10 fewer">-10</button><input id="sq" type="number" min="1" max="20000" step="10" inputmode="numeric" aria-label="Baskets"><button type="button" data-q="10" aria-label="10 more">+10</button><button type="button" data-q="100" aria-label="100 more">+100</button></div><span class="note">Up to 20,000.</span></label>
        <label class="field">Ships by<div class="row2"><input id="sdr" type="range" min="${dayIx(NEXTWORK)}" max="${R.days.length - 1}" step="1" aria-label="Day"><select id="sd" aria-label="Ships by">${R.days.filter(d => d >= NEXTWORK).map(d => `<option value="${d}">${fdw(d)}</option>`).join("")}</select></div>
          <div class="presets">${[7, 12, 21, 35].map(n => addDays(R.asOf, n)).filter(d => d <= R.horizon).map(d => `<button data-d="${d}">${fd(d)}</button>`).join("")}</div></label>
        <button class="btn pri wide" id="ssave"${DIS}>Check and promise</button>
        <span class="note">The check runs the order against every accepted one before anything is written. The store and its PO come after, when you promise.</span>
      </div></section>
      <div class="stackcol">
        <section class="panel" id="sans"></section>
        <section class="panel"><div class="ph"><h2>Baskets you can build, day by day</h2><div class="legend"><span><i style="background:color-mix(in srgb, var(--s1) 22%, transparent)"></i>8 simulations in 10</span><span><i class="ln" style="background:var(--s1)"></i>Safe with stock and orders placed</span><span><i style="background:color-mix(in srgb, var(--good) 22%, transparent)"></i>Reachable if you buy</span><span><i class="dash" style="border-color:var(--ink)"></i>The order</span></div></div><div class="pb"><div class="fig" id="sreach" style="height:320px"></div><div class="note">Click a day to move the order there.</div></div></section>
        <section class="panel"><div class="ph"><h2>What it takes</h2><span class="sub">Each part of the recipe on the day, after accepted store orders take theirs</span></div><div class="tw" id="sparts"></div></section>
      </div>
    </div>` : `<section class="panel" id="glist"></section>`);
  bindTabs("simulator");
  if (cur !== "sim") return orderList(main.querySelector("#glist"));
  const $ = s => main.querySelector(s);
  const sync = () => { $("#sp").value = sim.product; $("#sq").value = sim.qty; $("#sd").value = sim.by; $("#sdr").value = dayIx(sim.by); };
  const upd = () => { sync(); answer(); reach($("#sreach")); partsTable(); checkGoal(); };
  $("#sp").onchange = () => { sim.product = $("#sp").value; upd(); };
  $("#sq").oninput = () => { sim.qty = Math.min(20000, Math.max(1, Math.round(+$("#sq").value) || 1)); upd(); };
  main.querySelectorAll("[data-q]").forEach(b => b.onclick = () => { sim.qty = Math.min(20000, Math.max(1, sim.qty + +b.dataset.q)); upd(); });
  $("#sd").onchange = () => { sim.by = $("#sd").value; upd(); };
  $("#sdr").oninput = () => { sim.by = R.days[+$("#sdr").value]; upd(); };
  main.querySelectorAll("[data-d]").forEach(b => b.onclick = () => { sim.by = b.dataset.d; upd(); });
  $("#ssave").onclick = () => { if (CAN) promiseDrawer(); };
  upd();
}
/* The answer with a purchase comes from the API (GET /goal, quick): the same simulation, with the
   purchase added as a delivery. It runs once the controls rest, one request at a time. */
const goalKey = () => sim.product + "|" + sim.qty + "|" + sim.by;
let goalTimer = null;
function checkGoal() {
  const c = KEEP.cache.goal, k = goalKey();
  clearTimeout(goalTimer);
  if (c[k] || simulate(sim.product, sim.qty, sim.by).chance >= 0.9) return;
  goalTimer = setTimeout(async () => {
    if (KEEP.goalBusy) { KEEP.goalAgain = true; return; }
    const k2 = goalKey(), p = sim.product, q = sim.qty, b = sim.by;
    if (c[k2]) return;
    KEEP.goalBusy = true;
    try { c[k2] = await call(`/goal?product=${encodeURIComponent(p)}&baskets=${q}&by=${b}&quick=1`); } catch (e) { c[k2] = { error: e.message }; }
    KEEP.goalBusy = false;
    if (APP !== SELF || page !== "simulator" || !main.querySelector("#sans")) return;
    if (goalKey() === k2) { answer(); reach(main.querySelector("#sreach")); partsTable(); }
    if (KEEP.goalAgain) { KEEP.goalAgain = false; checkGoal(); }
  }, 250);
}
/* What to buy: the API plan once it is back, before that the same rule read from the table. */
function buyPlan(r) {
  const g = KEEP.cache.goal[goalKey()];
  if (g && g.withPurchase) return { from: "api", chance: g.withPurchase.chance, orders: g.withPurchase.orders, late: g.withPurchase.noOrderInTime || [], over: g.withPurchase.beyondCapacity || [] };
  if (g && !g.error && !g.withPurchase && g.chance !== undefined) return { from: "api", chance: g.chance, orders: [], late: [] };
  const orders = [], late = [];
  r.short.forEach(p => {
    if (!p.best || days(AS, p.best.by) < 0) return late.push(p.pt);
    const on = addDays(sim.by, -Math.max(p.best.lead, 1)) < AS ? AS : p.best.by;
    orders.push({ part: p.pt, supplier: p.best.s, units: Math.ceil(p.short), orderOn: on, orderBy: p.best.by, notBefore: null, arriveBy90: addDays(on, p.best.lead), value: null });
  });
  return { from: g && g.error ? "error" : "estimate", error: g && g.error, chance: null, orders, late };
}
/* The simulator table comes from the morning run (stock and SCO orders); the API answer also counts
   purchases approved since. Once it is back, its chance and its parts win, so the answer, the parts
   table and the chart say the same. */
function simNow() {
  let r = simulate(sim.product, sim.qty, sim.by);
  const g0 = KEEP.cache.goal[goalKey()];
  if (!(g0 && !g0.error && g0.chance !== undefined)) return { ...r, api: false };
  /* The most that is safe also comes from the API: the morning number misses purchases approved since. */
  const sure = g0.mostWith90 != null ? g0.mostWith90 : r.sure;
  if (r.chance < 0.9 && !g0.withPurchase && g0.chance >= 0.9) r = { ...r, chance: g0.chance, sure: Math.max(sure, Math.min(sim.qty, g0.mostWith90 || sim.qty)), later: null };
  else r = { ...r, chance: g0.chance, sure };
  const ap = Object.fromEntries((g0.parts || []).map(p => [p.part, p]));
  const parts = r.parts.map(p => { const a = ap[p.pt]; if (!a) return p; const short = Math.max(0, a.shortWith90 || 0); return { ...p, need: a.need, short, have: Math.max(0, a.need - short) }; }).sort((x, y) => y.short - x.short);
  return { ...r, parts, short: parts.filter(p => p.short > 0), api: true };
}
function answer() {
  const r = simNow(), api = r.api;
  const approvedToday = D.buy.buy.filter(b => decisions[buyKey(b)] && decisions[buyKey(b)].status === "approved").length;
  const host = main.querySelector("#sans"), safe = r.sure;
  const P = R.products[sim.product], arrives = P.buyArrives, tooSoon = !arrives || sim.by < arrives;
  const need = r.chance < 0.9, plan = need && !tooSoon ? buyPlan(r) : null, wp = plan && plan.chance;
  const orders = plan ? plan.orders : [], value = sum(orders, o => o.value || 0);
  const lastDay = orders.length ? orders.map(o => o.orderBy).sort()[0] : null, firstOn = orders.length ? orders.map(o => o.orderOn).sort()[0] : null;
  const notBefore = orders.map(o => o.notBefore).filter(Boolean).sort().pop();
  const tone = !need ? "good" : tooSoon ? "crit" : wp == null ? "info" : wp >= 0.9 ? "good" : wp >= 0.5 ? "warn" : "crit";
  const verdict = !need ? "Yes, with what you have" : tooSoon ? "Too soon to buy for it" : wp == null ? "Reachable if you buy" : wp >= 0.9 ? "Yes, if you buy" : "Risky even if you buy";
  const line = !need ? `${n0(sim.qty)} ${prod(sim.product)} by ${fd(sim.by)} is safe with the stock, the orders placed and the purchases approved.`
    : tooSoon ? `An order placed today arrives by ${arrives ? fd(arrives) : "no known day"}, after ${fd(sim.by)}.`
    : `Buy for ${n0(sim.qty - Math.min(safe, sim.qty))} more baskets and ${fd(sim.by)} works.`;
  const act = !need ? "Nothing to order for it." : tooSoon ? `The most you can promise for ${fd(sim.by)} is ${n0(safe)}.${r.later ? ` Or move the date: ${fd(r.later)} is safe without buying.` : arrives ? ` Or move the date to ${fd(arrives)} or later and buy for it.` : ""}`
    : `${orders.length ? "" : "No order can arrive in time. "}${plan.late.length ? `${plan.late.map(part).join(", ")} cannot arrive in time from any supplier. ` : ""}${r.later ? `Without buying, ${fd(r.later)} is the first safe day.` : ""}`;
  const fromStock = Math.min(safe, sim.qty), fromBuy = Math.max(0, sim.qty - safe);
  const pending = plan && plan.from === "estimate";
  const busy = need && !tooSoon && wp == null && plan.from !== "error";
  host.innerHTML = `<div class="answer">${busy ? `<div class="ringwait" role="status" aria-label="Simulating the purchase"><i class="spin"></i></div>` : ring(need && !tooSoon ? (wp == null ? null : wp) : r.chance, tone)}<div>${chip(tone, verdict, true)}<h2>${esc(line)}</h2><p>${esc(act)}</p></div></div>
    <div class="plan3">
      <div><span>Without buying anything</span><b>${pct(r.chance)}</b><em>Safe: ${n0(safe)} baskets${safe !== sim.qty && safe > 0 ? ` <button class="inl" id="useSafe">use it</button>` : ""}${api && approvedToday ? `<br>The ${approvedToday} purchase${approvedToday === 1 ? "" : "s"} approved today ${approvedToday === 1 ? "is" : "are"} counted; ${approvedToday === 1 ? "it covers" : "they cover"} the orders already accepted first.` : ""}</em></div>
      <div><span>${need ? `Buying for ${n0(fromBuy)} baskets` : "Buying"}</span><b>${!need ? "-" : tooSoon ? "Too late" : wp == null ? `<span class="wait">${plan.from === "error" ? "Not checked" : `<i class="spin xs"></i>Checking`}</span>` : pct(wp)}</b><em>${!need ? "Not needed" : tooSoon ? `An order today arrives by ${arrives ? fd(arrives) : "-"}` : plan.from === "error" ? esc(plan.error) : wp == null ? "Simulating the purchase as a delivery" : `${n0(sum(orders, o => o.units))} units, ${usd(value)}`}</em></div>
      <div><span>Order on</span><b>${need && !tooSoon && firstOn ? (firstOn <= NEXTWORK ? dayName(NEXTWORK) : fd(firstOn)) : "-"}</b><em>${need && !tooSoon && firstOn ? (lastDay ? `Last safe day ${fd(lastDay)}` : "") + (notBefore ? `, not before ${fd(notBefore)}` : "") : need && !tooSoon ? "No supplier in time" : "Nothing to order"}</em></div>
    </div>
    ${plan && plan.over && plan.over.length ? `<div class="pb" style="padding-top:0">${explain(plan.over.map(x => `<b>${n0(x.units)} ${esc(part(x.part))}</b> beyond what the suppliers in time have taken in a week.`).join("<br>"))}</div>` : ""}
    ${orders.length ? `<div class="planline"><h4 style="margin:0">What to order${pending ? ' <span class="wait">(estimate, checking)</span>' : ""}</h4>${orders.map(o => `<div class="po"><div><b>${n0(o.units)} ${esc(part(o.part))}</b> from ${esc(sup(o.supplier))}, order on ${o.orderOn <= NEXTWORK ? dayName(NEXTWORK) : fd(o.orderOn)}${o.arriveFrom ? `, arrives ${fd(o.arriveFrom)} to ${fd(o.arriveBy90)}` : ""}
      ${o.arriveFrom ? `<details><summary>Why this day, shelf life and humidity</summary><div class="note">${planWhy(o)}</div>${planFacts(o)}</details>` : ""}</div></div>`).join("")}<div class="note">Promise it and these purchases are approved with it; it is checked every morning and, while at risk, shows in Today with what to do.</div></div>` : ""}
`;
  const use = host.querySelector("#useSafe"); if (use) use.onclick = () => { sim.qty = Math.max(1, safe); renderSimulator(); };
}
/* Why that day, how fresh it is on the ship day, and the dock humidity when it lands. */
function planWhy(o) {
  const best = o.orderOn <= NEXTWORK ? `Order on ${dayName(NEXTWORK)}` : `Best day ${fd(o.orderOn)}`;
  const why = o.orderOn <= NEXTWORK ? "the day is close, so there is no later safe day" : o.notBefore && o.orderOn <= o.notBefore ? "the first day it no longer comes too close to expiry" : "the latest day on which even the slowest past delivery still lands in time, so the lot is as fresh as possible on the ship day";
  return `${best}: ${why}. Last safe day ${fd(o.orderBy)}.${o.notBefore ? ` Not before ${fd(o.notBefore)}: bought earlier, a fast delivery would have under ${o.storesNeedDays || 21} days of shelf life left on ${fd(sim.by)}.` : ""}${o.value != null ? ` ${usd(o.value)}.` : ""}`;
}
function planFacts(o) {
  if (!o.arriveFrom) return "";
  const sl = o.shelfLeftIfFast != null ? [o.shelfLeftIfFast, o.shelfLeftIfSlow] : [], need = o.storesNeedDays || 21, h = o.humidityOnArrival;
  const shelf = sl.length ? `<span>${chip(sl[0] >= need ? "good" : "crit", `${sl[0]} to ${sl[1]} days of shelf life left on ${fd(sim.by)}`)}<span class="note"> stores need ${need}; a delivery lasts ${o.freshLifeDays} days</span></span>` : "";
  let hum = "";
  if (h) {
    const cat = h.category ? esc(h.category.toLowerCase()) : "this part";
    hum = h.level === "act" || h.level === "watch"
      ? `${chip(h.level === "act" ? "crit" : "warn", `Dock humidity ${Math.round(h.peakHumidity)}% on ${fh(h.peakHour)}`)}<span class="note"> ${cat} ${h.level === "act" ? "needs action" : "is watched"} above ${h.level === "act" ? h.criticalAbove : h.warnAbove}%: take it to the core racks the day it arrives</span>`
      : h.level === "fine" ? `${chip("good", `Dock humidity fine for ${cat}`)}<span class="note"> peak ${Math.round(h.peakHumidity)}% while it can arrive, watch above ${h.warnAbove}%${h.partlyBeyondForecast ? `; the forecast ends ${fd(h.forecastTo)}` : ""}</span>`
      : h.level === "beyondForecast" ? `${chip("info", "Arrives after the humidity forecast")}<span class="note"> it ends ${fd(h.forecastTo)}; a promised order is checked again every morning and a humid spell at the dock opens an SCO issue</span>`
      : `<span class="note">No humidity limit for ${cat}.</span>`;
  }
  const cap = o.capacityPerWeek != null ? `<span>${chip("info", `${sup(o.supplier)} has taken up to ${n0(o.capacityPerWeek)} a week`)}<span class="note"> of this part, the most in its purchase history; above that the plan splits the order</span></span>` : "";
  return `<div class="facts2">${cap}<span>${chip("info", `Arrives ${fd(o.arriveFrom)} to ${fd(o.arriveBy90)}`)}<span class="note"> fast 1 in 10, slow 9 in 10 of past deliveries</span></span>${shelf}<span>${hum}</span></div>`;
}
function partsTable() {
  const r = simNow(), g = KEEP.cache.goal[goalKey()];
  const byPart = Object.fromEntries(((g && g.withPurchase && g.withPurchase.orders) || []).map(o => [o.part, o]));
  main.querySelector("#sparts").innerHTML = `<table><thead><tr><th>Part</th><th class="r">Per basket</th><th class="r">Needed</th><th class="r hide-m">Sure to have</th><th class="r">Short</th><th>Order more from</th></tr></thead><tbody>
    ${r.parts.map(p => { const o = byPart[p.pt]; return `<tr><td>${esc(part(p.pt))}</td><td class="r tn">${p.per}</td><td class="r tn">${n0(p.need)}</td><td class="r tn hide-m">${n0(p.have)}</td><td class="r tn">${p.short ? `<b style="color:var(--crit-ink)">${n0(p.short)}</b>` : chip("good", "0")}</td>
    <td>${!p.short ? '<span class="note">Covered</span>' : o ? `${esc(sup(o.supplier))}, by ${chip(days(AS, o.orderBy) <= 2 ? "serious" : "info", fd(o.orderBy))}` : !p.best ? chip("crit", "No supplier") : days(AS, p.best.by) >= 0 ? `${esc(sup(p.best.s))}, by ${chip(days(AS, p.best.by) <= 2 ? "serious" : "info", fd(p.best.by))}` : chip("crit", "Too late to order")}</td></tr>`; }).join("")}</tbody></table>`;
}
const oTone = o => o.status === "onTrack" ? "good" : o.status === "atRisk" ? "serious" : o.status === "pastDue" ? "crit" : "info";
const OLABEL = { onTrack: "On track", atRisk: "At risk", shipped: "Shipped", pastDue: "Past due", cancelled: "Cancelled" };
const oLabel = o => OLABEL[o.status] || o.status;
const oOpen = o => o.status === "onTrack" || o.status === "atRisk";
function orderList(host) {
  dataTable(host, { rows: promised, noun: "promised orders", sort: "by", page: 30,
    filters: [{ key: "q", type: "search", label: "Search", test: (o, v) => (o.uid + " " + (o.note || "")).toLowerCase().includes(v.toLowerCase()) },
      { key: "st", type: "chips", label: "Status", options: Object.entries(OLABEL).filter(([k]) => promised.some(o => o.status === k)), test: (o, v) => o.status === v },
      { key: "c", type: "select", label: "Store", options: D.stores.map(c => [c.id, c.name]), test: (o, v) => o.customer === v },
      { key: "p", type: "select", label: "Basket", options: BASKETS.map(p => [p, prod(p)]), test: (o, v) => o.product === v }],
    cols: [{ key: "status", label: "Status", render: o => chip(oTone(o), oLabel(o)), csv: oLabel },
      { key: "basket", label: "Order", sortv: o => prod(o.product), render: o => `<b>${n0(o.baskets)} ${esc(prod(o.product))}</b><div class="note">${esc(store(o.customer))}, ${esc(o.uid)}${o.note ? ", " + esc(o.note) : ""}</div>`, csv: o => `${o.baskets} ${prod(o.product)} for ${store(o.customer)}` },
      { key: "by", label: "Ships by", render: o => `<span class="nw">${fdw(o.by)}</span>`, csv: o => o.by },
      { key: "chance", label: "Chance", r: true, render: o => oOpen(o) ? pct(o.chance) : "-" },
      { key: "value", label: "Value", r: true, hide: true, render: o => usd(o.value) },
      { key: "todo", label: "What to do", nosort: true, hide: true, render: o => oOpen(o) ? esc(fixText(o.todo)) : '<span class="note">No more daily checks</span>' }],
    onRow: orderDrawer, empty: "No promised orders match. Promise one from the simulator." });
}
async function orderDrawer(o) {
  if (!o) return;
  let full = o;
  try { full = await call("/orders/" + encodeURIComponent(o.uid)); } catch (e) { /* the list row is enough to show it */ }
  const buys = (full.purchases || []).map(u => D.decided.find(a => a.uid === u)).filter(Boolean);
  const hist = (full.history || []).slice().reverse();
  openDrawer(`${dhead(chip(oTone(full), oLabel(full)), `${n0(full.baskets)} ${prod(full.product)} for ${store(full.customer)}`, `Ships by ${fdw(full.by)}. SCO sales order ${full.uid}${full.scoStatus ? " (" + full.scoStatus + ")" : ""}.${full.note ? " " + full.note : ""}`)}
    <div class="db">${statsHtml([["Parts ready by the day", oOpen(full) ? pct(full.chance) : "-", "checked for " + fd(full.checkedAsOf || AS)], ["Also ships that day", oOpen(full) ? pct(full.chanceShips) : "-", "with past handling delays"], ["When promised", pct(full.chanceAtPromise), "by " + esc(full.createdBy || "")], ["Value", usd(full.value), "baskets x store price"]])}
    ${oOpen(full) ? `<div><h4>What to do</h4><p style="margin:0">${esc(fixText(full.todo))}</p></div>` : ""}
    ${buys.length ? `<div><h4>Purchases approved with it</h4>${tableHtml({ head: ["Purchase", "Status"], rows: buys.map(a => [whatOf(a), a.status]) })}</div>` : ""}
    ${hist.length ? `<div><h4>Daily checks</h4>${tableHtml({ head: ["Day", "Status", "Chance", "Note"], rows: hist.map(h => [fd(h.asOf), OLABEL[h.status] || h.status || "", h.chance != null ? pct(h.chance) : "-", fixText(h.todo || "")]) })}</div>` : ""}</div>
    <div class="df">${oOpen(full) ? `<textarea id="cnote" placeholder="Why it is cancelled (goes on the order and the SCO issue)"></textarea>` : ""}<div class="acts">${oOpen(full) ? `<button class="btn" id="oc"${DIS}>Cancel order</button>` : ""}<button class="btn pri" id="os">Open in simulator</button></div></div>`, dr => {
    const c = dr.querySelector("#oc");
    if (c) c.onclick = () => {
      const note = dr.querySelector("#cnote").value.trim();
      if (!note) { toast("Say why it is cancelled."); return; }
      drawerBusy("Cancelling", "The SCO sales order becomes CANCELLED and its issue closes");
      post("/orders/" + encodeURIComponent(full.uid) + "/cancel", { note }, () => toast("Order cancelled: the SCO sales order is CANCELLED, the purchases approved with it are cancelled, and its parts are free for the next run."));
    };
    dr.querySelector("#os").onclick = () => { Object.assign(sim, { customer: full.customer, product: full.product, qty: full.baskets, by: full.by }); tab.simulator = "sim"; closeDrawer(); go("simulator"); };
  });
}
/* Check and promise: the server runs the order against every accepted one on the same futures,
   with and without the purchases it needs; only then can it be written to SCO. */
/* The store does not change the odds (the queue goes by committed day), so it is picked here,
   after the check, together with the note that goes to SCO. */
async function promiseDrawer() {
  const ask = { customer: sim.customer, product: sim.product, baskets: sim.qty, by: sim.by };
  const title = `${n0(ask.baskets)} ${prod(ask.product)}`;
  openDrawer(`${dhead(chip("info", "Checking"), title, `Ships by ${fdw(ask.by)}`)}<div class="db"><div class="dwait" role="status"><i class="spin"></i><b>Running it against every accepted order</b><span>Same simulations with and without it, so a change in another order is its effect. A few seconds.</span></div></div>`);
  let r;
  try { r = await call(`/promise?customer=${encodeURIComponent(ask.customer)}&product=${encodeURIComponent(ask.product)}&baskets=${ask.baskets}&by=${ask.by}`); }
  catch (e) { if (e.status === 401) return signOut("Signed out: the API no longer accepts this user."); toast(e.message); closeDrawer(); return; }
  if (!wrap.classList.contains("open")) return;
  const wp = r.withPurchase, best = r.needsPurchase && wp ? wp : null;
  const harmed = best ? wp.harmed : r.harmed;
  const tone = r.canPromise ? "good" : "crit";
  const verdict = r.canPromise ? (best ? "Can be promised with the purchases" : "Can be promised") : "Cannot be promised";
  const rows = harmed.map(h => [h.order.slice(0, 13), store(h.customer), fd(h.committed), pct(h.chanceBefore), pct(h.chanceAfter)]);
  openDrawer(`${dhead(chip(tone, verdict), title, `Ships by ${fdw(ask.by)}. ${r.canPromise ? "Checked against every accepted order." : r.why[0].toUpperCase() + r.why.slice(1) + "."}`)}
    <div class="db">${statsHtml([["Parts ready, as things are", pct(r.chance), "stock and orders placed"], ["With the purchases", wp ? pct(wp.chance) : "-", wp ? `${wp.orders.length} purchase${wp.orders.length === 1 ? "" : "s"}, ${usd(sum(wp.orders, o => o.value || 0))}; checked again against every accepted order, so it can differ from the estimate on the page` : "not needed"],
      ["Accepted orders hurt", n0(harmed.length), "losing 5 points or more"], ["Also ships that day", pct(best ? wp.chanceShips : r.chanceShips), "with past handling delays"]])}
    ${best && wp.orders.length ? `<div><h4>Approved with the promise</h4>${wp.orders.map(o => `<div class="po"><div><b>${n0(o.units)} ${esc(part(o.part))}</b> from ${esc(sup(o.supplier))}, order on ${o.orderOn <= NEXTWORK ? dayName(NEXTWORK) : fd(o.orderOn)}, arrives ${fd(o.arriveFrom)} to ${fd(o.arriveBy90)}</div></div>`).join("")}</div>` : ""}
    ${rows.length ? `<div><h4>Accepted orders it would hurt</h4>${tableHtml({ head: ["Order", "Store", "Ships", "Before", "After"], rows })}</div>` : ""}
    ${r.canPromise ? `<div class="ctl"><h4>Who it is for</h4>
      <label class="field">Store<select id="pc">${D.stores.map(c => `<option value="${esc(c.id)}"${c.id === ask.customer ? " selected" : ""}>${esc(c.name)}</option>`).join("")}</select></label>
      <label class="field">Note<input id="pn" type="text" maxlength="200" placeholder="Store PO number, who asked"></label></div>` : ""}
    <div class="note">${esc(r.rule)}</div></div>
    <div class="df"><div class="acts"><button class="btn" id="pb">Back</button>${r.canPromise ? `<button class="btn pri" id="pp"${DIS}>Promise${best ? ` and approve ${wp.orders.length} purchase${wp.orders.length === 1 ? "" : "s"}` : " this order"}</button>` : ""}</div></div>`, dr => {
    dr.querySelector("#pb").onclick = closeDrawer;
    const b = dr.querySelector("#pp");
    if (b) b.onclick = () => {
      const customer = dr.querySelector("#pc").value, note = dr.querySelector("#pn").value.trim();
      sim.customer = customer;
      drawerBusy("Promising", best ? "Writing the SCO sales order and approving the purchases" : "Writing the SCO sales order");
      KEEP.tab.simulator = "orders";
      post("/orders", Object.assign({}, ask, { customer, withPurchase: !!best, note }), (app, o) => toast(o ? `Promised to ${store(customer)}: ${o.uid} is now an SCO sales order, checked every morning.` : "Promised."))
        .then(x => { if (!x) KEEP.tab.simulator = "sim"; });
    };
  });
}
function reach(host) {
  const nt = host.parentElement && host.parentElement.querySelector(".note"), nApp = D.buy.buy.filter(b => decisions[buyKey(b)] && decisions[buyKey(b)].status === "approved").length;
  if (nt) nt.textContent = "Click a day to move the order there." + (nApp && simNow().api ? ` The curves are from this morning's run; the bar, the answer and the parts table also count the ${nApp} purchase${nApp === 1 ? "" : "s"} approved since.` : "");
  sized(host, (W, H) => {
    const P = R.products[sim.product], k = P.kits, m = { l: 48, r: 14, t: 12, b: 40 };
    const max = Math.max(sim.qty * 1.15, ...k.map(v => v[18])), st = niceStep(max), top = Math.ceil(max / st) * st;
    const x = i => m.l + (W - m.l - m.r) * i / (R.days.length - 1), y = v => m.t + (H - m.t - m.b) * (1 - Math.min(v, top) / top);
    const base = H - m.b;
    let g = "";
    for (let v = 0; v <= top; v += st) g += `<line x1="${m.l}" x2="${W - m.r}" y1="${y(v)}" y2="${y(v)}" stroke="var(${v ? "--line2" : "--line"})"/><text x="${m.l - 6}" y="${y(v) + 4}" text-anchor="end">${n0(v)}</text>`;
    R.days.forEach((d, i) => { if (i % (W < 520 ? 14 : 7) === 0) g += `<text x="${x(i)}" y="${H - 4}" text-anchor="middle">${fd(d)}</text>`; });
    /* From the day an order placed today arrives, any number is reachable by buying for it. */
    if (P.buyArrives && P.buyArrives <= R.horizon) {
      const xa = x(dayIx(P.buyArrives));
      g += `<rect x="${xa}" y="${m.t}" width="${W - m.r - xa}" height="${base - m.t}" fill="var(--good)" opacity=".08"/>`;
      g += `<line x1="${xa}" x2="${xa}" y1="${m.t}" y2="${base}" stroke="var(--good-ink)" stroke-width="1.5" stroke-dasharray="2 3"/>`;
      const right = xa + 6 + 190 < W - m.r;
      g += `<text x="${right ? xa + 6 : xa - 6}" y="${m.t + 12}" text-anchor="${right ? "start" : "end"}" class="lab" style="fill:var(--good-ink);paint-order:stroke;stroke:var(--panel);stroke-width:4px">Every part ordered today is here</text>`;
      g += `<text x="${right ? xa + 6 : xa - 6}" y="${m.t + 27}" text-anchor="${right ? "start" : "end"}" style="fill:var(--good-ink);paint-order:stroke;stroke:var(--panel);stroke-width:4px">${fd(P.buyArrives)}, the slowest part, 9 in 10</text>`;
    }
    const band = k.map((v, i) => `${x(i)},${y(v[18])}`).join(" ") + " " + k.map((v, i) => `${x(i)},${y(v[2])}`).reverse().join(" ");
    g += `<polygon points="${band}" fill="var(--s1)" opacity=".18"/>`;
    g += `<path d="${k.map((v, i) => (i ? "L" : "M") + x(i).toFixed(1) + "," + y(v[2]).toFixed(1)).join("")}" fill="none" stroke="var(--s1)" stroke-width="2.5"/>`;
    const di = dayIx(sim.by), r = simNow(), safe = Math.min(r.sure, sim.qty);
    const tooSoon = !P.buyArrives || sim.by < P.buyArrives, plan = r.chance < 0.9 && !tooSoon ? buyPlan(r) : null;
    g += `<line x1="${m.l}" x2="${W - m.r}" y1="${y(sim.qty)}" y2="${y(sim.qty)}" stroke="var(--ink)" stroke-width="1.2" stroke-dasharray="5 4" opacity=".6"/>`;
    /* The order as a bar: the part the stock covers, and the part a purchase has to bring. */
    const gx = x(di), bw2 = 10;
    g += `<rect x="${gx - bw2 / 2}" y="${y(safe)}" width="${bw2}" height="${Math.max(0, base - y(safe))}" rx="3" fill="var(--s1)"/>`;
    if (sim.qty > safe) g += `<rect x="${gx - bw2 / 2}" y="${y(sim.qty)}" width="${bw2}" height="${Math.max(0, y(safe) - y(sim.qty) - 2)}" rx="3" fill="${tooSoon ? "var(--crit)" : "var(--good)"}" opacity="${tooSoon ? ".55" : "1"}"/>`;
    const tone = r.chance >= 0.9 ? "var(--good)" : tooSoon ? "var(--crit)" : plan && plan.chance != null ? (plan.chance >= 0.9 ? "var(--good)" : plan.chance >= 0.5 ? "var(--warn)" : "var(--crit)") : "var(--ink3)";
    g += `<circle cx="${gx}" cy="${y(sim.qty)}" r="7" fill="${tone}" stroke="var(--panel)" stroke-width="3"/>`;
    const txt = r.chance >= 0.9 ? `${n0(sim.qty)} by ${fd(sim.by)}: ${pct(r.chance)} without buying` : tooSoon ? `${n0(sim.qty)} by ${fd(sim.by)}: too soon to buy` : `${n0(sim.qty)} by ${fd(sim.by)}: ${plan && plan.chance != null ? pct(plan.chance) : "checking"} if you buy`;
    const lx = gx + 12 + 230 < W - m.r ? gx + 12 : gx - 12;
    g += `<text x="${lx}" y="${Math.max(m.t + 44, y(sim.qty) - 10)}" text-anchor="${lx > gx ? "start" : "end"}" class="lab" style="paint-order:stroke;stroke:var(--panel);stroke-width:4px">${txt}</text>`;
    /* The order window under the axis: too early (it would expire first), then the days to order. */
    if (plan && plan.orders.length) {
      const last = plan.orders.map(o => o.orderBy).sort()[0], nb = plan.orders.map(o => o.notBefore).filter(Boolean).sort().pop();
      const yy = base + 6, a0 = x(0), a1 = nb ? x(dayIx(nb)) : a0, a2 = x(dayIx(last));
      if (nb && a1 > a0) g += `<rect x="${a0}" y="${yy}" width="${a1 - a0}" height="6" rx="3" fill="var(--ink3)" opacity=".35" data-tip="${esc(`<b>Too early to order</b>Bought before ${fd(nb)}, it would be too close to expiry on ${fd(sim.by)}`)}"/>`;
      if (a2 >= a1) g += `<rect x="${a1}" y="${yy}" width="${Math.max(4, a2 - a1)}" height="6" rx="3" fill="var(--good)" data-tip="${esc(`<b>Order window</b>${nb ? "From " + fd(nb) : "From today"} to ${fd(last)}`)}"/>`;
    }
    const bw = (W - m.l - m.r) / R.days.length;
    k.forEach((v, i) => g += `<rect x="${x(i) - bw / 2}" y="${m.t}" width="${bw}" height="${base - m.t}" fill="transparent" style="cursor:pointer" data-tip="${esc(`<b>${fdw(R.days[i])}</b>With what you have and what is coming: ${n0(v[2])}<br>Typical ${n0(v[10])}<br>Best 1 in 10: ${n0(v[18])}${P.buyArrives && R.days[i] >= P.buyArrives ? "<br>More if you order today" : ""}`)}" data-i="${i}"/>`);
    host.innerHTML = `<svg role="img" aria-label="Baskets that can be built per day, and from which day a purchase helps">${g}</svg>`; bindTips(host);
    host.querySelectorAll("[data-i]").forEach(n => n.onclick = () => { sim.by = R.days[+n.dataset.i]; hideTip(); renderSimulator(); });
  });
}

/* ===== Store orders ===== */
/* Nothing ships before the working day on screen: a simulated day before it reads as that day. */
const onOrAfter = d => d && d < NEXTWORK ? NEXTWORK : d;
/* Chance bands from the orders themselves (lowest, middle, highest third): fixed cut-offs put every order in one band. */
const BANDS = (() => { const ps = D.orders.filter(o => !o.late).map(o => o.p).sort((a, b) => a - b); if (!ps.length) return null;
  const q = f => ps[Math.min(ps.length - 1, Math.floor(ps.length * f))], lo = q(1 / 3), hi = q(2 / 3);
  return { lo, hi, label: [["low", `Chance ${pct(ps[0])} to ${pct(lo)}`], ["mid", `${pct(lo)} to ${pct(hi)}`], ["high", `${pct(hi)} to ${pct(ps[ps.length - 1])}`]] }; })();
const band = o => o.late ? "late" : !BANDS ? "mid" : o.p < BANDS.lo ? "low" : o.p < BANDS.hi ? "mid" : "high";
function chanceCell(o) {
  if (o.late) return chip("crit", "Late");
  const col = o.p >= 0.9 ? "var(--good)" : o.p >= 0.5 ? "var(--warn)" : "var(--crit)";
  return `<div class="chance"><div class="bar"><b style="width:${o.p * 100}%;background:${col}"></b></div><span class="tn">${pct(o.p)}</span></div>`;
}
function renderOrders() {
  if (tab.orders === "wait") { tab.orders = "list"; KEEP.ordersPreset = { w: "wait" }; }
  const cur = tab.orders || "list", late = D.orders.filter(o => o.late), pre = KEEP.ordersPreset; KEEP.ordersPreset = null;
  main.innerHTML = head("Store orders", `About ${n0(S.ordersOnTime)} of ${S.openOrders} open orders ship on their committed day. ${S.alreadyLate} are late on ${fdw(AS)}; by ${dayName(NEXTWORK)}, ${WAVE.orders.filter(o => o.late).length} of the ${WAVE.orders.length} to ship are past due (Today). Every count uses the day the order was promised (committed), not the day the store first asked for.`) + `
    <div class="kpis">
      <div class="kpi"><div class="l">On time, average</div><div class="v">${n0(S.ordersOnTime)}<small>of ${S.openOrders}</small></div><div class="c">${S.p10} to ${S.p90} in 8 simulations of 10</div></div>
      <div class="kpi"><div class="l">Late on ${DOW[dt(AS).getDay()]}</div><div class="v">${S.alreadyLate}</div><div class="c">${n0(sum(late, o => o.baskets))} baskets; by ${dayName(NEXTWORK)}, ${WAVE.orders.filter(o => o.late).length} past due (Today)</div></div>
      <div class="kpi"><div class="l">Open revenue at risk</div><div class="v">${usdk(revenueAtRisk())}</div><div class="c">of ${usdk(sum(M.revenue, r => r.open))} still to ship</div></div>
      <div class="kpi"><div class="l">Planned baskets we cannot build</div><div class="v">${n0(S.planNever)}</div><div class="c">of ${n0(S.planBaskets)} planned to ${fd(D.horizon)}</div></div>
    </div>` + tabsHtml("orders", [["list", "Orders", D.orders.length], ["revenue", "Revenue by basket", M.revenue.length], ["plan", "Demand plan by week"]]) + `<section class="panel" id="obody"></section>`;
  bindTabs("orders");
  const host = main.querySelector("#obody");
  if (cur === "revenue") return revenue(host);
  if (cur === "plan") { host.innerHTML = `<div class="ph"><h2>Demand plan baskets per week</h2><div class="legend"><span><i style="background:var(--s1)"></i>On time</span><span><i style="background:var(--s2)"></i>Late</span><span><i style="background:var(--s3)"></i>No parts</span></div></div><div class="pb"><div class="fig" id="weeks"></div></div>`; return weeks(host.querySelector("#weeks")); }
  const held = [...new Set(D.orders.map(missItem).filter(Boolean))].sort((a, b) => part(a) < part(b) ? -1 : 1);
  dataTable(host, { rows: D.orders, noun: "orders", sort: "due", preset: pre,
    filters: [{ key: "q", type: "search", label: "Search store", test: (o, v) => (o.customer || "").toLowerCase().includes(v.toLowerCase()) },
      { key: "w", type: "chips", label: "Pick list " + DOW[dt(NEXTWORK).getDay()], options: [["ok", "Ships " + DOW[dt(NEXTWORK).getDay()]], ["wait", "Waits for stock"], ["late", "Late on " + DOW[dt(AS).getDay()]]], test: (o, v) => { if (v === "late") return !!o.late; const w = WSTAT.get(o.id); return !!w && (v === "ok") === !!w.complete; } },
      { key: "h", type: "select", label: "Missing part", options: held.map(p => [p, part(p)]), test: (o, v) => missItem(o) === v },
      { key: "d", type: "select", label: "Due", options: [["past", "Already past"], ["week", "Next 7 days"], ["two", "8 to 21 days"], ["later", "Later"]], test: (o, v) => { const n = days(AS, o.due); return v === "past" ? n < 0 : v === "week" ? n >= 0 && n <= 7 : v === "two" ? n > 7 && n <= 21 : n > 21; } }],
    cols: [{ key: "customer", label: "Store" }, { key: "due", label: "Due", render: o => `<span class="nw tn">${fd(o.due)}</span>`, csv: o => o.due }, { key: "baskets", label: "Baskets", r: true },
      { key: "p", label: "Chance on time", sortv: o => o.late ? -1 : o.p, render: chanceCell, csv: o => o.late ? "late" : o.p.toFixed(3) }, { key: "p50", label: "Likely ships", hide: true, render: o => `<span class="nw tn">${fd(onOrAfter(o.p50))}</span>`, csv: o => onOrAfter(o.p50) },
      { key: "wave", label: "Pick list " + DOW[dt(NEXTWORK).getDay()], sortv: o => { const w = WSTAT.get(o.id); return w ? (w.complete ? 0 : 1) : 2; }, render: waveCell, csv: o => { const w = WSTAT.get(o.id); return w ? (w.complete ? "on the list" : "waits: " + w.short.map(s => s.units + " " + part(s.item)).join(", ")) : "later"; } },
      { key: "part", label: "Missing part", hide: true, sortv: o => part(missItem(o) || "zz"), render: o => missItem(o) ? esc(part(missItem(o))) : (WSTAT.get(o.id) || {}).complete ? "-" : '<span class="note">No single part</span>', csv: o => missItem(o) ? part(missItem(o)) : "" }],
    onRow: openOrder });
}
function revenue(host) {
  const rows = M.revenue.map(r => ({ ...r, name: prod(r.product), safe: r.open - r.atRisk })).sort((a, b) => b.closed + b.open - a.closed - a.open);
  const max = Math.max(...rows.map(r => r.closed + r.open));
  host.innerHTML = `<div class="ph"><h2>Revenue by basket</h2><div class="legend"><span><i style="background:var(--s1)"></i>Shipped</span><span><i style="background:var(--s3)"></i>Open, likely on time</span><span><i style="background:var(--s2)"></i>Open, at risk</span></div></div>
    <div class="pb"><div class="hbars">${rows.map(r => `<div class="hb" data-tip="${esc(`<b>${esc(r.name)}</b>Shipped ${usd(r.closed)}<br>Open ${usd(r.open)} (${n0(r.openUnits)} baskets)<br>At risk ${usd(r.atRisk)}`)}"><span class="n">${esc(r.name)}</span><div class="tr"><b style="width:${r.closed / max * 100}%;background:var(--s1)"></b><b style="width:${r.safe / max * 100}%;background:var(--s3)"></b><b style="width:${r.atRisk / max * 100}%;background:var(--s2)"></b></div><span class="v">${usdk(r.closed + r.open)}</span></div>`).join("")}</div></div>
`;
  bindTips(host);
}
function openOrder(o) {
  const why = [], w = WSTAT.get(o.id), ws = waveShort(o), mi = missItem(o);
  if (w) why.push(w.complete ? `On ${dayName(NEXTWORK)}'s pick list: every part is in stock with more than ${WAVE.minDays} days left${o.late ? ", and late orders are picked first" : ""}.` : `Not on ${dayName(NEXTWORK)}'s pick list: short ${ws.map(s => n0(s.units) + " " + part(s.item)).join(", ")} in stock. ${w.onArrival ? `The deliveries due by ${dayName(NEXTWORK)} cover it once received.` : "No delivery due by then covers it."}`);
  if (o.late) why.push(`Committed for ${fdw(o.due)}, already past.`);
  else if (!w || !w.complete) why.push(`All parts in hand by the committed day in ${pct(o.pParts)} of the simulations.`);
  if (!w) why.push(o.part ? `The part missing most often: ${part(o.part)}, short in ${pct(o.pBlocked)} of the simulations.` : "No single part holds it: the parts exist but not all in time for the committed day.");
  const fix = mi ? D.buy.buy.find(b => b.item === mi) : null;
  /* What brings the missing part: the deliveries not received yet that carry it. */
  const coming = mi ? INB.filter(x => x.lines.some(l => l.item === mi)).sort((a, b) => (a.eta || a.committed || "") < (b.eta || b.committed || "") ? -1 : 1).slice(0, 4) : [];
  const now = o.p50 && o.p50 <= NEXTWORK;
  openDrawer(`${dhead(o.late ? chip("crit", "Late") : chip(o.p >= 0.9 ? "good" : o.p >= 0.5 ? "warn" : "crit", pct(o.p) + " on time"), o.customer, `SCO sales order ${o.id}, ${o.baskets} basket${o.baskets > 1 ? "s" : ""}`)}
    <div class="db">${ws.length ? explain(`<b>Waits for ${esc(ws.map(s => n0(s.units) + " " + part(s.item)).join(", "))}.</b> It goes on ${dayName(NEXTWORK)}'s pick list once ${w.onArrival ? `the deliveries due by ${dayName(NEXTWORK)} are received` : "more stock is ordered and arrives"}. The figures below are the simulations from ${fdw(AS)}'s run, which count those deliveries arriving.`) : w ? explain(`<b>Ships ${fdw(NEXTWORK)}</b>, on the pick list.${o.late ? ` Tell the store: it was due ${fdw(o.due)}.` : ""}`) : o.late ? explain(now ? "<b>Likely ships today</b> in most simulations. Pack it first, it is already past its day." : `<b>Likely ships ${fd(o.p50)}</b>${mi ? `, once ${esc(part(mi))} arrives` : ""}. Tell the store the new day.`) : ""}
    ${statsHtml([["Committed", fd(o.due), o.late ? "already past" : o.due < NEXTWORK ? "past due by " + dayName(NEXTWORK) : days(AS, o.due) + " days from " + fdw(AS)], ["Chance on time", pct(o.p), "share of the simulations"], ["Likely ships", fd(w && w.complete ? NEXTWORK : onOrAfter(o.p50)), w && w.complete ? "on the pick list" : "the most typical simulation"], ["Ships by", fd(onOrAfter(o.p90)), "9 simulations in 10"]])}
    ${coming.length ? `<div><h4>${esc(part(mi))} on the way</h4>${tableHtml({ head: ["Supplier", "Purchase order", "Committed", "Status"], rows: coming.map(x => [sup(x.supplier), shipPOs(x) || "-", fd(x.committed), lateBy(x) ? lateBy(x) + " days late by " + dayName(NEXTWORK) : "on time"]) })}</div>` : ""}
    <div><h4>Why</h4><ul class="why">${why.map(w => `<li>${esc(w)}</li>`).join("")}</ul></div>
    ${fix ? `<div class="explain">${INFO}<div>The suggested purchase of <b>${n0(fix.units)} ${esc(part(fix.item))}</b> helps this order. <button class="inl" id="fix">Open it</button></div></div>` : ""}</div>`, dr => {
    const f = dr.querySelector("#fix"); if (f) f.onclick = () => openItem(buyItem(fix));
  });
}

/* ===== Purchases ===== */
const shipState = p => p.shippedUnits > 0 || p.shipmentStatus ? "transit" : "notshipped";
function renderPurchases() {
  const cur = tab.purchases === "onorder" ? "decide" : tab.purchases || "decide", sugg = D.buy.buy.filter(b => !decisions[buyKey(b)]);
  const op = M.openPurchases, inTransit = op.filter(p => shipState(p) === "transit");
  const received = sum(M.suppliers, s => s.delivered);
  main.innerHTML = head("Purchases", "What to buy, what you already approved, and what is already on order in SCO.") + `
    <div class="steps">
      <div class="step"><span class="dot">${chip("info", "Not bought")}</span><b>${sugg.length}</b><span>1. Suggested</span><em>Waiting for your yes, ${usdk(sum(sugg, b => b.value))}</em></div>
      <div class="step"><span class="dot">${chip("brand", "Counts as coming")}</span><b>${tracked.filter(a => a.status === "approved").length}</b><span>2. Approved</span><em>You said yes. ${(n => n ? `${n} ordered in SCO today` : "The order goes to SCO on its order day")(tracked.filter(inSco).length)}.</em></div>
      <div class="step"><span class="dot">${chip("brand", "Bought")}</span><b>${op.length}</b><span>3. On order in SCO</span><em>Purchase lines: ${op.length - inTransit.length} not shipped, ${inTransit.length} on ${INB.length} deliveries on the road</em></div>
      <div class="step"><span class="dot">${chip("good", "Received")}</span><b>${n0(received)}</b><span>4. Arrived</span><em>Deliveries received so far</em></div>
    </div>` + tabsHtml("purchases", [["decide", "To decide", sugg.length + D.buy.reduce.length], ["approved", "Approved and after", tracked.length], ["plan", "Buy plan timeline"]]) + `<div id="pbody"></div>`;
  bindTabs("purchases");
  const host = main.querySelector("#pbody");
  if (cur === "decide") {
    host.innerHTML = explain(`Suggested purchases are <b>not bought yet</b>. Approving one makes it count as on the way, so it is never suggested twice; the <b>purchase order goes to SCO</b> at once, or on its order day if that comes later. With all ${D.buy.buy.length} purchases and ${D.buy.reduce.length} cuts of this morning's plan${(n => n ? ` (${n} approved since)` : "")(D.buy.buy.filter(b => decisions[buyKey(b)]).length)}: <b>+${n0(C.withBoth.basketsOnTime - C.now.basketsOnTime)}</b> baskets on time and <b>${usdk(C.now.expiredValue - C.withBoth.expiredValue)}</b> less lost to expiry.`) +
      `<section class="panel mb"><div class="ph"><h2>New purchases</h2><span class="sub">${sugg.length} waiting, ${usdk(sum(sugg, b => b.value))}</span></div><div id="t1"></div></section>
       <section class="panel"><div class="ph"><h2>Reduce open purchase lines</h2><span class="sub">Units that would expire before any basket uses them</span></div><div id="t2"></div></section>`;
    dataTable(host.querySelector("#t1"), { rows: sugg, noun: "purchases", sort: "orderBy", empty: "All suggestions are decided.",
      filters: [{ key: "s", type: "select", label: "Supplier", options: [...new Set(D.buy.buy.map(b => b.supplier))].map(s => [s, sup(s)]), test: (b, v) => b.supplier === v },
        { key: "w", type: "chips", label: "When", options: [["now", "Order in 2 days"], ["later", "Later"]], test: (b, v) => (days(AS, b.orderBy) <= 2) === (v === "now") }],
      cols: [{ key: "orderBy", label: "Order by", render: b => days(AS, b.orderBy) <= 0 ? chip("crit", "Today") : `<span class="tn nw">${fd(b.orderBy)}</span>`, csv: b => b.orderBy }, { key: "item", label: "Part", sortv: b => part(b.item), render: b => `<b>${n0(b.units)} ${esc(part(b.item))}</b>` },
        { key: "supplier", label: "Supplier", hide: true, sortv: b => sup(b.supplier), render: b => esc(sup(b.supplier)) }, { key: "arriveBy", label: "Arrives by", hide: true, render: b => fd(b.arriveBy), csv: b => b.arriveBy },
        { key: "value", label: "Value", r: true, render: b => usd(b.value), csv: b => b.value }, { key: "st", label: "Status", nosort: true, render: () => chip("info", "Not bought") }],
      onRow: b => openItem(buyItem(b)) });
    dataTable(host.querySelector("#t2"), { rows: D.buy.reduce, noun: "lines", sort: "requestedShip",
      filters: [{ key: "s", type: "select", label: "Supplier", options: [...new Set(D.buy.reduce.map(b => b.supplier))].map(s => [s, sup(s)]), test: (b, v) => b.supplier === v },
        { key: "i", type: "select", label: "Part", options: [...new Set(D.buy.reduce.map(b => b.item))].map(s => [s, part(s)]), test: (b, v) => b.item === v }],
      cols: [{ key: "requestedShip", label: "Ships", render: r => `<span class="tn nw">${fd(r.requestedShip)}</span>`, csv: r => r.requestedShip }, { key: "item", label: "Part", sortv: r => part(r.item), render: r => `${esc(part(r.item))}<div class="note">${esc(poRef((POL[r.purchaseOrderLine] || {}).po || String(r.purchaseOrderLine).replace(/-\d+$/, ""), r.purchaseOrderLine))}</div>`, csv: r => part(r.item) + " " + r.purchaseOrderLine },
        { key: "supplier", label: "Supplier", hide: true, sortv: r => sup(r.supplier), render: r => esc(sup(r.supplier)) }, { key: "units", label: "On line", r: true, hide: true, render: r => n0(r.units) },
        { key: "reduceBy", label: "Reduce by", r: true, render: r => `<b>${n0(r.reduceBy)}</b>` }, { key: "keep", label: "Keep", r: true, render: r => n0(r.keep) }, { key: "value", label: "Saved", r: true, render: r => usd(r.value), csv: r => r.value }] });
  } else if (cur === "approved") {
    const col = st => tracked.filter(a => st.includes(inSco(a) ? "ordered" : a.status));
    const rej = D.decided.filter(a => a.kind === "buy" && a.status === "rejected");
    const card = a => `<button class="card" data-u="${esc(a.uid)}"><b>${n0(a.units)} ${esc(part(a.item))}</b><span>${esc(sup(a.supplier))}, ${a.status === "rejected" ? esc(a.note) : (inSco(a) ? "ordered, due " : a.status === "approved" ? "approved " : a.status === "ordered" ? "ordered, due " : "arrived, asked for ") + fd(a.status === "approved" && !inSco(a) ? a.decidedAt : a.arriveBy)}</span><br><span class="note">${esc(a.uid)}</span></button>`;
    const c1 = col(["approved"]), c2 = col(["ordered"]), c3 = col(["arrived", "done"]);
    host.innerHTML = explain("Approving places the purchase order in SCO, at once or on its order day. The card moves by itself when the delivery arrives. Nothing here needs a click.") + `<section class="panel"><div class="pb"><div class="board">
      <div class="col"><h3>Approved <span>${c1.length}</span></h3><p>Waits for its order day</p>${c1.map(card).join("") || '<div class="empty">Nothing waits for its order day.</div>'}</div>
      <div class="col"><h3>Ordered in SCO <span>${c2.length}</span></h3><p>The PO is in SCO: bought</p>${c2.map(card).join("") || '<div class="empty">Approve a purchase and its order shows here.</div>'}</div>
      <div class="col"><h3>Arrived <span>${c3.length}</span></h3><p>Received at the warehouse</p>${c3.map(card).join("") || '<div class="empty">Moves here when the delivery is received.</div>'}</div>
      <div class="col"><h3>Rejected <span>${rej.length}</span></h3><p>Kept in History</p>${rej.map(card).join("") || '<div class="empty">Nothing rejected.</div>'}</div>
    </div></div></section>`;
    host.querySelectorAll("[data-u]").forEach(n => n.onclick = () => actionDrawer(D.decided.find(a => a.uid === n.dataset.u)));
  } else {
    const span = days(AS, D.horizon), x = s => Math.max(0, Math.min(100, days(AS, s) / span * 100));
    const ticks = []; for (let i = 0; i <= span; i += 7) ticks.push(addDays(AS, i));
    host.innerHTML = `<section class="panel"><div class="ph"><h2>Buy plan</h2><div class="legend"><span><i style="background:var(--brand)"></i>Order to arrival</span><span><i style="background:var(--brand-soft)"></i>Baskets it covers</span><span><i style="background:var(--crit)"></i>Today</span></div></div>
      <div class="tl"><div class="tr2 axis"><div></div><div class="ticks">${ticks.map(t => `<span style="left:${x(t)}%">${fd(t)}</span>`).join("")}</div><div></div></div>
      ${D.buy.buy.map(b => `<div class="tr2" data-b="${esc(buyKey(b))}"><div><b>${n0(b.units)} ${esc(part(b.item))}</b><div class="note">${esc(sup(b.supplier))}, order by ${fd(b.orderBy)}</div></div>
        <div class="track"><div class="cov" style="left:${x(b.neededFrom)}%;width:${Math.max(1, x(b.coversDueDatesTo) - x(b.neededFrom))}%"></div><div class="lead" style="left:${x(b.orderBy)}%;width:${Math.max(1, x(b.arriveBy) - x(b.orderBy))}%"></div><div class="today"></div></div>
        <div style="text-align:right">${decisions[buyKey(b)] ? chip(decisions[buyKey(b)].status === "rejected" ? "info" : "brand", decisions[buyKey(b)].status === "rejected" ? "Rejected" : decisions[buyKey(b)].status === "approved" && !inSco(decisions[buyKey(b)].a) ? "Approved" : "Ordered in SCO") : chip("info", "Not bought")}</div></div>`).join("")}</div></section>`;
    host.querySelectorAll("[data-b]").forEach(n => n.onclick = () => openItem(buyItem(D.buy.buy.find(b => buyKey(b) === n.dataset.b))));
  }
}

/* ===== Late deliveries ===== */
/* Every delivery not received yet, against the day the supplier committed to: the list Sam
   calls suppliers from on Monday morning (contest problem 1). */
function renderInbound() {
  const late = lateNow(), soon = dueSoon(), when = x => x.daysLate > 0 ? "late" : x.committed && days(AS, x.committed) <= 7 ? "week" : "later";
  const lateSup = [...new Set(late.map(x => x.supplier))];
  const asks = D.suggestions.expedite.filter(x => x.gainBaskets >= 10 && !decisions["exp:" + x.ref]);
  const sh = shortItem(), waits = (sh && !sh.done ? [{ it: sh, rec: (OFFERS[sh.offer].options.find(p => p.recommended) || {}).name || "" }] : []).concat(Object.values(OFFERS).filter(o => o.waiting && o.issue.startsWith("BO-LATE-")).map(o => {
    const x = D.suggestions.expedite.find(e => lateOffer(e.ref) === o.issue && e.gainBaskets >= 10);
    return { it: x ? rushItem(x) : lateItem(o.issue), rec: (o.options.find(p => p.recommended) || {}).name || "" };
  }));
  main.innerHTML = head("Late deliveries", "Every delivery not received yet, against the day the supplier committed to. Call from the top of the list.") + `
    <div class="kpis k5">
      <button class="kpi" data-go="suppliers"><div class="l">On time vs committed</div><div class="v">${pct(supOnTime())}</div><div class="c">${KEEP.how ? "Task 1, s" : "S"}ame as the SCO KPI. By supplier: On-time KPI</div></button>
      <div class="kpi"><div class="l">Late now</div><div class="v">${late.length}<small>deliveries</small></div><div class="c">${n0(sum(late, shipUnits))} units past the committed day</div></div>
      <div class="kpi"><div class="l">Due in the next 7 days</div><div class="v">${soon.length}<small>deliveries</small></div><div class="c">${n0(sum(soon, shipUnits))} units</div></div>
      <div class="kpi"><div class="l">Suppliers to call</div><div class="v">${lateSup.length}</div><div class="c">${esc(lateSup.slice(0, 2).map(sup).join(", "))}${lateSup.length > 2 ? " and more" : ""}</div></div>
      <button class="kpi" data-go="today"><div class="l">Ask to deliver sooner</div><div class="v">${asks.length}</div><div class="c">${asks.length ? `${asks.map(x => "+" + n0(x.gainBaskets)).join(" and ")} baskets on time, each measured alone, in Today` : "Nothing to ask"}</div></button>
    </div>${waits.length ? `<section class="panel mb"><div class="ph"><div><h2>SCO waits for your choice</h2><div class="sub">Baskets wait for these parts and deliveries. Open one, compare its options and choose; SCO carries it out. A basket can wait for more than one of them, so the counts do not add up.</div></div></div><div class="waits">${waits.map(w => `<button class="waitrow" data-w="${esc(w.it.offer)}"><span>${esc(w.it.title)}</span>${chip("info", w.rec)}</button>`).join("")}</div></section>` : ""}<section class="panel" id="ib"></section>`;
  main.querySelectorAll("[data-w]").forEach(b => { b.onclick = () => openItem(waits.find(w => w.it.offer === b.dataset.w).it); });
  dataTable(main.querySelector("#ib"), { rows: INB, noun: "deliveries", sort: "late", dir: -1, page: 20,
    filters: [{ key: "w", type: "chips", label: "When", options: [["late", "Late now"], ["week", "Due in 7 days"], ["later", "Later"]], test: (x, v) => when(x) === v },
      { key: "s", type: "select", label: "Supplier", options: [...new Set(INB.map(x => x.supplier))].map(s => [s, sup(s)]), test: (x, v) => x.supplier === v }],
    cols: [{ key: "late", label: "Status", sortv: x => x.daysLate || -days(AS, x.committed || AS) / 1000, render: x => x.here ? hereChip(x) : x.daysLate ? chip(x.daysLate > 3 ? "crit" : "serious", lateTxt(x)) : x.eta && x.eta < AS ? chip("warn", "Expected " + fd(x.eta) + ", not here") : chip("info", "Due " + fd(x.committed)), csv: x => x.daysLate },
      { key: "supplier", label: "Supplier", sortv: x => sup(x.supplier), render: x => esc(sup(x.supplier)), csv: x => sup(x.supplier) },
      { key: "what", label: "What", nosort: true, render: x => `<b>${esc(shipWhat(x))}</b><div class="note">${esc(shipPOs(x))}</div>`, csv: x => shipWhat(x) + " " + shipPOs(x) },
      { key: "committed", label: "Committed", render: x => `<span class="nw tn">${fd(x.committed)}</span>`, csv: x => x.committed },
      { key: "eta", label: "Carrier ETA", hide: true, render: x => `<span class="nw tn">${fd(x.eta)}</span>${x.eta && x.eta < AS && !x.here ? ' <span class="note">not here</span>' : ""}`, csv: x => x.eta },
      { key: "units", label: "Units", r: true, sortv: shipUnits, render: x => n0(shipUnits(x)), csv: shipUnits }],
    onRow: inboundDrawer, empty: "No delivery matches these filters." });
}
function inboundDrawer(x) {
  if (!x) return;
  const rush = D.suggestions.expedite.find(e => e.ref === x.shipment || x.lines.some(l => l.line === e.ref));
  const carry = x.lines.filter(l => waitingFor().has(l.item)), nWait = ((M.wave || {}).orders || []).filter(o => !o.complete).length;
  const S0 = M.suppliers.find(s => s.id === x.supplier) || {}, who = S0.contact || S0.phone ? `Contact: ${[S0.contact, S0.phone].filter(Boolean).join(", ")}. ` : "SCO has no contact or phone for this supplier (its Supplier record leaves them empty). ";
  const ask = (carry.length ? `It carries ${n0(sum(carry, l => l.units))} ${part(carry[0].item)}: ${nWait} store orders for ${dayName(NEXTWORK)} wait for it. ` : "") + `Ask ${sup(x.supplier)} about ${shipPOs(x) || "shipment " + short(x.shipment)}: committed for ${fd(x.committed)}${lateBy(x) ? `, ${lateBy(x)} days late by ${dayName(NEXTWORK)}` : ""}. ${who}Ask for the new arrival day and log it below: it goes to the delivery in SCO.`;
  openDrawer(`${dhead(x.here ? hereChip(x) : x.daysLate ? chip(x.daysLate > 3 ? "crit" : "serious", lateTxt(x)) : chip("info", "Due " + fd(x.committed)), `${sup(x.supplier)}: ${shipWhat(x)}`, `Shipment ${short(x.shipment)}, ${x.here ? "received in SCO" : x.status ? "in SCO: " + x.status.toLowerCase() + ", not received" : "not shipped"}. ${n0(shipUnits(x))} units.`)}
    <div class="db">${statsHtml([["Committed", x.committed ? fd(x.committed) : "-", "the day the supplier promised"], ["Requested", x.requested ? fd(x.requested) : "-", "the day we asked for"], ["Expected", x.eta ? fd(x.eta) : "-", "the carrier's estimate"], ["Lines", x.lines.length, n0(shipUnits(x)) + " units"]])}
    ${x.here ? `<div><h4>In SCO's stock</h4>${tableHtml({ head: ["Lot", "Item", "Units", "Expires"], rows: (x.newLots || []).map(l => [l.lotNumber || short(l.lot), part(l.item), n0(l.units), fd(l.expires)]) })}</div>` : `<div><h4>On the call</h4><p style="margin:0">${esc(ask)}</p></div>${carry.length && shortItem() && !shortItem().done ? explain(`${esc(shortItem().title)}. <button class="inl" id="shortd">Compare the options in SCO</button>`) : ""}`}
    <div><h4>Lines</h4>${tableHtml({ head: ["Purchase order", "Item", "Units"], rows: x.lines.map(l => [poRef(l.po, l.line) || "-", part(l.item), n0(l.units)]) })}</div>
    ${carry.length || x.here ? "" : rush ? `<div class="explain">${INFO}<div>Getting it sooner puts <b>${n0(rush.gainBaskets)} more baskets</b> on time. <button class="inl" id="rush">Open the request</button></div></div>` : `<div class="note">No request to deliver sooner is suggested for it: ${D.suggestions.expedite.some(e => String(e.ref).startsWith(x.shipment) || x.lines.some(l => e.ref === l.line)) ? "in the simulations, on its day it puts fewer than 10 more baskets on time" : `it is not one of the ${D.suggestions.expedite.length} deliveries that most late baskets wait for, the ones the simulations test`}.</div>`}
    ${x.lastCall ? `<div class="result">Called by ${esc(x.lastCall.by)} ${esc(whenAt(x.lastCall.at))}${x.lastCall.eta ? ", new ETA " + fd(x.lastCall.eta) : ""}: ${esc(x.lastCall.note)} <button class="inl" id="callu">Open the call</button></div>` : ""}
    <div class="note">Supplier record: <button class="inl" id="sup">on-time history of ${esc(sup(x.supplier))}</button></div></div>
    ${x.here ? `<div class="df"></div>` : `<div class="df"><textarea id="note" placeholder="What did they say? It goes to History."></textarea>
      <div class="acts"><label class="field" style="flex:1;min-width:150px;margin:0">New arrival day, if they gave one<select id="eta"><option value="">No new day given</option>${Array.from({ length: 30 }, (_, i) => addDays(NEXTWORK, i)).map(d => `<option value="${d}">${fdw(d)}</option>`).join("")}</select></label><button class="btn pri" id="logc"${DIS}>${x.lastCall ? "Log another call" : "Log the call"}${andNext()}</button></div></div>`}`, dr => {
    const r = dr.querySelector("#rush"); if (r) r.onclick = () => openItem(rushItem(rush));
    const cu = dr.querySelector("#callu"); if (cu) cu.onclick = () => actionDrawer(D.decided.find(a => a.uid === x.lastCall.uid));
    const sd = dr.querySelector("#shortd"); if (sd) sd.onclick = () => openItem(shortItem());
    const lc = dr.querySelector("#logc"); if (lc) lc.onclick = () => {
      const n = dr.querySelector("#note"), eta = dr.querySelector("#eta").value;
      if (!n.value.trim()) { n.style.borderColor = "var(--crit)"; n.placeholder = "Write what they said first."; n.focus(); return; }
      drawerBusy("Saving the call", eta ? "Writing the new ETA to the delivery in SCO" : "Writing it to History");
      post("/actions", { kind: "chase", ref: x.shipment, decision: "approve", note: n.value.trim(), eta }, () => toast(eta ? `Call logged. The delivery from ${sup(x.supplier)} is now expected ${fd(eta)} in SCO.` : "Call logged."));
    };
    dr.querySelector("#sup").onclick = () => { const s = supRows().find(z => z.id === x.supplier); if (s) supplierDrawer(s); };
  });
}

/* ===== Suppliers ===== */
const supRows = () => M.suppliers.map(s => ({ ...s, com: s.delivered ? s.onTimeCommitted / s.delivered : 0, req: s.delivered ? s.onTimeRequested / s.delivered : 0, openValue: sum(M.openPurchases.filter(p => p.supplier === s.id), p => p.value), openLines: M.openPurchases.filter(p => p.supplier === s.id).length, rush: D.suggestions.expedite.filter(x => x.supplier === s.id && x.gainBaskets >= 10 && !decisions["exp:" + x.ref]), lateNow: INB.filter(x => x.supplier === s.id && x.daysLate > 0).length }));
function renderSuppliers() {
  const sp = supRows();
  const all = sum(sp, s => s.delivered), allCom = sum(sp, s => s.onTimeCommitted) / all, allReq = sum(sp, s => s.onTimeRequested) / all;
  const worst = sp.filter(s => s.delivered > 0).sort((a, b) => a.com - b.com)[0], risk = sp.slice().sort((a, b) => b.lateBaskets - a.lateBaskets)[0], mxL = Math.max(1, ...sp.map(z => z.lateBaskets));
  main.innerHTML = head("Supplier on-time KPI", (KEEP.how ? "Task 1: o" : "O") + "n-time delivery for each supplier, the same numbers as the SCO cube and the two Business KPIs, and how many late baskets wait for each one. Three questions, three answers: who keeps promises worst (past deliveries), who is most late now (open deliveries), whose deliveries most late baskets wait for (simulation).") + scoLine(["SupplierOnTimeCommitted", "SupplierOnTimeRequested"]) + `
    <div class="kpis">
      <div class="kpi"><div class="l">On time vs committed date</div><div class="v">${pct(allCom)}</div><div class="c">${n0(sum(sp, s => s.onTimeCommitted))} of ${n0(all)} deliveries</div></div>
      <div class="kpi"><div class="l">On time vs requested date</div><div class="v">${pct(allReq)}</div><div class="c">${n0(sum(sp, s => s.onTimeRequested))} of ${n0(all)} deliveries</div></div>
      <div class="kpi"><div class="l">Least reliable vs promise</div><div class="v" style="font-size:19px;white-space:normal">${esc(worst.name)}</div><div class="c">${pct(worst.com)} vs committed, ${pct(worst.req)} vs requested, over ${n0(worst.delivered)} deliveries${(m => m && m.lateNow && m.id !== worst.id ? `. Most late now: ${esc(m.name)}, ${m.lateNow}` : "")(sp.slice().sort((a, b) => b.lateNow - a.lateNow)[0])}</div></div>
      <div class="kpi"><div class="l">Most late baskets wait for</div><div class="v" style="font-size:19px;white-space:normal">${esc(risk.name)}</div><div class="c">${n0(risk.lateBaskets)} baskets late to ${fd(D.horizon)}, waiting for its deliveries</div></div>
    </div>
    ${explain("Two dates, two questions. <b>Committed</b>: did the supplier keep the date it promised? <b>Requested</b>: did it arrive when we asked? Both come from the deliveries received in SCO. Requested scores higher here because suppliers often commit to a day earlier than the one we asked for, then miss it by a day or two: late against their promise, still in time for us.")}
    <div class="grid g-2 mb">
      <section class="panel"><div class="ph"><h2>On time by supplier</h2><div class="legend"><span><i style="background:var(--s1)"></i>vs committed</span><span><i style="background:var(--s2)"></i>vs requested</span></div></div>
        <div class="pb"><div class="hbars">${sp.slice().sort((a, b) => a.com - b.com).map(s => `<div class="hb" data-tip="${esc(`<b>${esc(s.name)}</b>${s.onTimeCommitted} of ${s.delivered} by the committed date<br>${s.onTimeRequested} of ${s.delivered} by the requested date`)}"><span class="n">${esc(s.name)}</span><div class="pair"><div class="tr"><b style="width:${s.com * 100}%;background:var(--s1)"></b></div><div class="tr"><b style="width:${s.req * 100}%;background:var(--s2)"></b></div></div><span class="v">${pct(s.com)}<br><span class="muted">${pct(s.req)}</span></span></div>`).join("")}</div></div></section>
      <section class="panel"><div class="ph"><h2>Late baskets waiting for each supplier</h2><span class="sub">In the simulations, the delivery each late basket was waiting for</span></div>
        <div class="pb"><div class="hbars">${sp.slice().sort((a, b) => b.lateBaskets - a.lateBaskets).map(s => `<div class="hb"><span class="n">${esc(s.name)}</span><div class="tr"><b style="width:${s.lateBaskets / mxL * 100}%;background:var(--s1)"></b></div><span class="v">${n0(s.lateBaskets)}</span></div>`).join("")}</div></div></section>
    </div>
    <section class="panel" id="st"></section>`;
  dataTable(main.querySelector("#st"), { rows: sp, noun: "suppliers", sort: "com",
    filters: [{ key: "r", type: "chips", label: "Show", options: [["late", "Late now"], ["yes", "Can deliver sooner"]], test: (s, v) => v === "late" ? s.lateNow > 0 : s.rush.length > 0 }],
    cols: [{ key: "name", label: "Supplier" }, { key: "com", label: "vs committed", r: true, render: s => pct(s.com) }, { key: "req", label: "vs requested", r: true, render: s => pct(s.req) },
      { key: "delivered", label: "Deliveries", r: true, hide: true }, 
      { key: "inTransit", label: "On a truck", r: true, hide: true }, { key: "openValue", label: "Open PO value", r: true, render: s => usdk(s.openValue), csv: s => s.openValue.toFixed(2) },
      { key: "lateNow", label: "Late now", r: true, render: s => s.lateNow ? chip("serious", s.lateNow + " late") : "-", csv: s => s.lateNow },
      { key: "rush", label: "Ask sooner", r: true, sortv: s => s.rush.length, render: s => s.rush.length ? chip("warn", s.rush.length + " to ask") : "-", csv: s => s.rush.length }],
    onRow: supplierDrawer });
  bindTips(main);
}
function supplierDrawer(s) {
  openDrawer(`${dhead(chip(s.com >= 0.7 ? "good" : s.com >= 0.55 ? "warn" : "serious", pct(s.com) + " on time"), s.name, `${s.delivered} deliveries, ${s.openLines} purchase lines not received yet`)}
    <div class="db">${statsHtml([["vs committed", pct(s.com), s.onTimeCommitted + " of " + s.delivered], ["vs requested", pct(s.req), s.onTimeRequested + " of " + s.delivered], ["Late baskets", n0(s.lateBaskets), "waiting for its deliveries"]])}
    <div><h4>On time vs committed, by week of arrival</h4><div class="hbars">${s.weeks.map(w => `<div class="hb"><span class="n">Week of ${fd(w.week)}</span><div class="tr"><b style="width:${w.onTime / w.delivered * 100}%;background:var(--s1)"></b></div><span class="v">${w.onTime}/${w.delivered}</span></div>`).join("")}</div></div>
    ${s.rush.length ? `<div><h4>Ask to deliver sooner</h4>${tableHtml({ head: ["Purchase order", "Part", "Units", "Gain"], rows: s.rush.map(x => { const f = rushFacts(x); return [poRef(f.po, f.line) || "-", part(x.item), n0(x.units), "+" + n0(x.gainBaskets) + " baskets"]; }) })}</div>` : ""}</div>`);
}

/* ===== Humidity ===== */
function renderHumidity() {
  const lim = M.limits;
  /* Each zone against the lowest limit of the stock it holds (packaging at the dock tolerates more than cookies). */
  const LIM = Object.fromEntries(lim.map(l => [l.category, l]));
  const zlim = z => { const ls = [...new Set(M.lots.filter(l => l.zone === z).map(l => CAT[l.item]))].map(c => LIM[c]).filter(Boolean); const m = ls.length ? ls.reduce((a, l) => l.criticalAbove < a.criticalAbove ? l : a) : cookies;
    const sp = D.spells.find(s => s.zoneCode === z && LIM[s.limitCategory]); return sp && LIM[sp.limitCategory].criticalAbove <= m.criticalAbove ? LIM[sp.limitCategory] : m; };
  const zstat = z => { const hs = M.humidityHours.filter(h => h[z] != null), L = zlim(z); if (!hs.length) return { now: 0, peak: { [z]: 0, hour: AS + " 00:00" }, L, over: 0, overW: 0 }; /* "Now" is the last hour of the data day, not its first. */ const last = hs.filter(h => String(h.hour).slice(0, 10) <= AS).pop() || hs[0], peak = hs.reduce((a, h) => h[z] > a[z] ? h : a, hs[0]); return { now: last[z], nowHour: last.hour, peak, L, over: hs.filter(h => h[z] > L.criticalAbove).length, overW: hs.filter(h => h[z] > L.warnAbove).length }; };
  main.innerHTML = head("Humidity", (KEEP.how ? "Task 3. " : "") + "Hourly forecast for the warehouse, estimated per zone, against the limit of each product category. Every humid spell becomes an SCO issue with what to do.") + scoLine(["HumidityCriticalHours"], `${D.spells.length} SCO issues, one per humid spell, each analysed by SCO.`) + `
    ${(w => w && w.rows ? `<div class="feed">${icon("humidity", "info")}<div><b>Weather feed:</b> ${n0(w.rows)} hourly values from Open-Meteo${(m => m ? ` (snapshot of ${fd(m[1])}: past weather up to that day, forecast after it)` : " (live)")(/snapshot (\d{4}-\d\d-\d\d)/i.exec(w.source || ""))}, ${fh(w.fromHour)} to ${fh(w.toHour)}, loaded by the SCO Data Integration pipeline. Each zone is estimated from the outdoor value.${(p => p && p.production ? `<details class="note"><summary>How the readings get here: the SCO pipeline, ${p.running ? "running" : "stopped"}${p.errors ? ", " + p.errors + " in error" : ""}</summary>Pipeline in the SCO production <span class="tn">${esc(p.production)}</span>, ${p.running ? "running" : "stopped"}: file service <span class="tn">${esc(p.service.split(".").pop())}</span>, transformation <span class="tn">${esc(p.transform.split(".").pop())}</span>, process <span class="tn">${esc(p.process.split(".").pop())}</span>. ${p.messages == null ? "Message count not available yet." : `${n0(p.messages)} messages (counted ${esc(whenAt(p.countedAt))})${p.lastMessageAt ? ", the last " + esc(whenAt(p.lastMessageAt)) : ""}, ${p.errors ? p.errors + " in error" : "none in error"}.`}</details>` : "")(w.pipeline)}</div></div>` : "")((D.health || {}).weather)}
    <div class="zonecards">${["DOCK", "PERIM", "CORE"].map(z => { const s = zstat(z); const tone = s.over ? "crit" : s.peak[z] > s.L.warnAbove ? "warn" : "good"; return `<section class="panel zone"><div style="display:flex;justify-content:space-between;gap:8px"><h3><span class="sw" style="background:${ZCOL[z]}"></span>${esc(zname(z))}</h3>${chip(tone, tone === "crit" ? "Act" : tone === "warn" ? "Watch" : "Fine")}</div><p>${esc(ZONES[z].description)}</p>
      <div class="nums"><div><b>${Math.round(s.now)}%</b><span>estimate for ${esc(fh(s.nowHour || AS))}</span></div><div><b>${Math.round(s.peak[z])}%</b><span>peak, ${fh(s.peak.hour)}</span></div><div><b>${s.over} h</b><span>above ${s.L.criticalAbove}%, act (${esc(s.L.category.toLowerCase())})</span></div><div><b>${s.overW} h</b><span>above ${s.L.warnAbove}%, watch; next 7 days</span></div></div></section>`; }).join("")}</div>
    <section class="panel mb"><div class="ph"><h2>Next 7 days, hour by hour</h2><div class="legend">${["DOCK", "PERIM", "CORE"].map(z => `<span><i class="ln" style="background:${ZCOL[z]}"></i>${ZSHORT[z]}</span>`).join("")}<span><i class="dash" style="border-color:var(--ink3)"></i>Outdoor</span><span>Dashed: act above ${["DOCK", "PERIM", "CORE"].map(z => `${ZSHORT[z].toLowerCase()} ${zlim(z).criticalAbove}%`).join(", ")}</span></div></div><div class="pb"><div class="fig" id="hchart" style="height:280px"></div></div></section>
    ${tabsHtml("humidity", [["spells", "Humid spells and SCO issues", D.spells.length], ["limits", "Limits by category", lim.length]])}<section class="panel" id="hbody"></section>`;
  bindTabs("humidity");
  humChart(main.querySelector("#hchart"), Object.fromEntries(["DOCK", "PERIM", "CORE"].map(z => [z, zlim(z).criticalAbove])));
  const host = main.querySelector("#hbody");
  if ((tab.humidity || "spells") === "limits") {
    dataTable(host, { rows: lim, noun: "categories", cols: [{ key: "category", label: "Category" }, { key: "warnAbove", label: "Watch above", r: true, render: l => l.warnAbove + "%" }, { key: "criticalAbove", label: "Act above", r: true, render: l => l.criticalAbove + "%" }, { key: "note", label: "Why", nosort: true, hide: true }] });
    return;
  }
  const checked = s => decisions["hum:" + s.uid] || history.find(h => h.issue === s.uid && h.status !== "cancelled" && h.status !== "withdrawn");
  dataTable(host, { rows: D.spells, noun: "spells", sort: "startHour",
    filters: [{ key: "r", type: "chips", label: "Risk", options: [["Critical", "Spells to act on"], ["Watch", "Spells to watch"]], test: (s, v) => s.riskLevel === v },
      { key: "z", type: "select", label: "Zone", options: M.zones.map(z => [z.code, z.name]), test: (s, v) => s.zoneCode === v },
      { key: "c", type: "select", label: "Category", options: lim.map(l => [l.category, l.category]), test: (s, v) => s.categories.includes(v) }],
    cols: [{ key: "startHour", label: "When", render: s => `<span class="nw">${fh(s.startHour)}</span><div class="note">${s.hours} h above ${s.warnAbove}% (watch); act above ${s.criticalAbove}%</div>`, csv: s => s.startHour }, { key: "zoneCode", label: "Zone", sortv: s => ZSHORT[s.zoneCode], render: s => `<span class="nw"><span class="sw" style="background:${ZCOL[s.zoneCode]}"></span>${ZSHORT[s.zoneCode]}</span>`, csv: s => zname(s.zoneCode) },
      { key: "peakHumidity", label: "Peak", r: true, render: s => s.peakHumidity + "%" }, { key: "categories", label: "Stock", hide: true }, { key: "riskLevel", label: "Risk", render: s => chip(s.riskLevel === "Critical" ? "crit" : "warn", s.riskLevel === "Critical" ? "Act" : "Watch"), csv: s => s.riskLevel },
      { key: "lots", label: "Lots", r: true, hide: true }, { key: "issue", label: "SCO issue", sortv: s => checked(s) ? 1 : 0, render: s => `<span class="tn muted nw">${esc(s.uid)}</span> ` + (checked(s) ? chip("good", "Checked") : String(s.endHour).slice(0, 10) < NEXTWORK ? chip("info", "Over by " + DOW[dt(NEXTWORK).getDay()]) : chip("warn", "Open")), csv: s => checked(s) ? "checked" : String(s.endHour).slice(0, 10) < NEXTWORK ? "over" : "open" }],
    onRow: s => { const it = items().find(i => i.key === "hum:" + s.uid); if (it) return openItem(it); openDrawer(`${dhead(chip(s.riskLevel === "Critical" ? "crit" : "warn", s.riskLevel === "Critical" ? "Act" : "Watch"), humItem(s).title, `${zname(s.zoneCode)}, ${fh(s.startHour)}. ${s.categories}, up to ${s.peakHumidity}%`)}<div class="db">${statsHtml([["Peak", s.peakHumidity + "%", fh(s.peakHour)], ["Lots", s.lots, n0(s.units) + " units" + pullTxt(s)]])}${s.exposedLots && s.exposedLots.length ? lotsHtml(s.exposedLots, humItem(s).lotsMove) : ""}<div><h4>What to do</h4><ul class="why"><li>${esc(s.action)}</li><li>${esc(s.verification)}</li></ul></div><div class="note">SCO issue ${esc(s.uid)}, owner: ${esc(s.owner)}. It shows up in Today by the working day before it starts.</div></div>`); } });
}
function humChart(host, lims) {
  sized(host, (W, H) => {
    const hs = M.humidityHours, m = { l: 40, r: 12, t: 10, b: 24 }, x = i => m.l + (W - m.l - m.r) * i / (hs.length - 1), y = v => m.t + (H - m.t - m.b) * (1 - v / 100);
    let g = "";
    for (let v = 0; v <= 100; v += 25) g += `<line x1="${m.l}" x2="${W - m.r}" y1="${y(v)}" y2="${y(v)}" stroke="var(${v ? "--line2" : "--line"})"/><text x="${m.l - 6}" y="${y(v) + 4}" text-anchor="end">${v}%</text>`;
    hs.forEach((h, i) => { if (h.hour.endsWith(" 00")) g += `<line x1="${x(i)}" x2="${x(i)}" y1="${m.t}" y2="${H - m.b}" stroke="var(--line2)"/>${W > 560 || dt(h.hour).getDay() % 2 ? `<text x="${x(i) + 4}" y="${H - 6}">${DOW[dt(h.hour).getDay()]} ${dt(h.hour).getDate()}</text>` : ""}`; });
    Object.entries(lims || { PERIM: cookies.criticalAbove }).forEach(([z, v]) => { g += `<line x1="${m.l}" x2="${W - m.r}" y1="${y(v)}" y2="${y(v)}" stroke="${ZCOL[z]}" stroke-width="1.2" stroke-dasharray="5 4"/>`; });
    const path = k => hs.map((h, i) => (i ? "L" : "M") + x(i).toFixed(1) + "," + y(h[k] ?? 0).toFixed(1)).join("");
    g += `<path d="${path("outdoor")}" fill="none" stroke="var(--ink3)" stroke-width="1.2" stroke-dasharray="3 3"/>`;
    ["CORE", "PERIM", "DOCK"].forEach(z => g += `<path d="${path(z)}" fill="none" stroke="${ZCOL[z]}" stroke-width="2"/>`);
    const step = Math.max(1, Math.round(hs.length / (W / 6))), bw = step * (W - m.l - m.r) / hs.length;
    hs.forEach((h, i) => { if (i % step === 0) g += `<rect x="${x(i) - bw / 2}" y="${m.t}" width="${bw}" height="${H - m.t - m.b}" fill="transparent" data-tip="${esc(`<b>${fh(h.hour)}</b>Dock ${h.DOCK}%<br>Perimeter ${h.PERIM}%<br>Core ${h.CORE}%<br>Outdoor ${h.outdoor}%`)}"/>`; });
    host.innerHTML = `<svg role="img" aria-label="Humidity per zone, next 7 days">${g}</svg>`; bindTips(host);
  });
}

/* ===== Expiry and lots ===== */
const lotState = l => l.expires.slice(0, 10) <= NEXTWORK ? "expired" : l.expires.slice(0, 10) <= addDays(NEXTWORK, 21) ? "under21" : "ok";
function renderExpiry() {
  const cur = tab.expiry || "pick", U = shelfOn(NEXTWORK), T = D.shelf.totals, all = U.all, nr = U.share, DAY = dayName(NEXTWORK);
  main.innerHTML = head("Stock and lots", `${KEEP.how ? "Task 2 and the expiring stock of Task 4. " : ""}Pack the oldest good stock first. ${pct(nr)} of the stock cannot go to a store on ${DAY}: stores need 21 days of shelf life, so a lot shipped ${fdw(NEXTWORK)} must expire after ${fdy(U.end)}.`) + scoLine(["StockNotStoreReady"], `SCO counts on the data day, ${fdw(AS)}; this page counts on ${DAY}, the shipping day, so it is higher here.`) +
    tabsHtml("expiry", [["pick", "Next lot to pick"], ["overview", "Expiring stock"], ["lots", "All lots", M.lots.length]]) + `<div id="ebody"></div>`;
  bindTabs("expiry");
  const host = main.querySelector("#ebody");
  if (cur === "pick") return pickLot(host);
  if (cur === "lots") {
    host.innerHTML = `<section class="panel" id="lt"></section>`;
    return dataTable(host.querySelector("#lt"), { rows: M.lots, noun: "lots", sort: "expires",
      filters: [{ key: "q", type: "search", label: "Search lot", test: (l, v) => (l.lot + " " + (l.lotNumber || "")).toLowerCase().includes(v.toLowerCase()) },
        { key: "st", type: "chips", label: "Status", options: [["expired", "Expired by " + DOW[dt(NEXTWORK).getDay()]], ["under21", "21 days or less"], ["ok", "Store ready"]], test: (l, v) => lotState(l) === v },
        { key: "i", type: "select", label: "Item", options: [...new Set(M.lots.map(l => l.item))].sort().map(i => [i, part(i)]), test: (l, v) => l.item === v }],
      cols: [{ key: "expires", label: "Expires", render: l => `<span class="tn nw">${fdy(l.expires)}</span>`, csv: l => l.expires.slice(0, 10) }, { key: "item", label: "Item", sortv: l => part(l.item), render: l => esc(part(l.item)) },
        { key: "units", label: "Units", r: true, render: l => n0(l.units) }, { key: "st", label: "Status", sortv: lotState, render: l => ({ expired: chip("crit", "Expired by " + DOW[dt(NEXTWORK).getDay()]), under21: chip("warn", "21 days or less"), ok: chip("good", "Store ready") })[lotState(l)], csv: lotState },
        { key: "zone", label: "Where", sortv: l => ZSHORT[l.zone] || "", render: l => esc(ZSHORT[l.zone] || "-"), csv: l => l.zone },
        { key: "lot", label: "Lot", hide: true, render: l => `<span class="tn muted">${esc(l.lot.slice(0, 8))}</span>`, csv: l => l.lot }] });
  }
  const it = D.shelf.byItem.filter(i => i.projectedExpiredValue > 0).sort((a, b) => b.projectedExpiredValue - a.projectedExpiredValue), max = (it[0] || {}).projectedExpiredValue || 1;
  host.innerHTML = `<section class="panel mb"><div class="ph"><h2>Stock on ${DAY}, ${n0(all)} units</h2>${chip(nr > 0.2 ? "crit" : "warn", "Not store ready: " + pct(nr) + " (SCO warns above 20%)")}</div>
      <div class="pb"><div class="stack100"><div style="flex:${U.usable};background:var(--s1)">${pct(U.usable / all)}</div><div style="flex:${U.under21};background:var(--s2)">${pct(U.under21 / all)}</div><div style="flex:${Math.max(U.expired, all * 0.02)};background:var(--crit)"></div></div>
      <div class="stack-leg"><div><b>${n0(U.usable)}</b><span class="legend"><span><i style="background:var(--s1)"></i>Store ready</span></span></div><div><b>${n0(U.under21)}</b><span class="legend"><span><i style="background:var(--s2)"></i>21 days or less left, ${usdk(U.under21Value)}</span></span></div><div><b>${n0(U.expired)}</b><span class="legend"><span><i style="background:var(--crit)"></i>Expired by ${DAY}, ${usdk(U.expiredValue)}</span></span></div></div></div></section>
    <div class="grid g-2">
      <section class="panel"><div class="ph"><h2>Where the money expires</h2><span class="sub">Unused by ${fd(D.horizon)}: ${usdk(T.projectedExpiredValue)}</span></div><div class="pb"><div class="hbars">${it.map(i => `<div class="hb" data-tip="${esc(`<b>${esc(i.itemName)}</b>${n0(i.projectedExpiredUnits)} units, ${usd(i.projectedExpiredValue)}<br>${n0(i.under21Units)} under 21 days now`)}"><span class="n">${esc(i.itemName)}</span><div class="tr"><b style="width:${Math.max(0.5, i.projectedExpiredValue / max * 100)}%;background:var(--s1)"></b></div><span class="v">${usdk(i.projectedExpiredValue)}</span></div>`).join("")}</div></div></section>
      <section class="panel"><div class="ph"><h2>Use before it expires</h2><span class="sub">Cannot ship to a store on ${DAY}: use in kits, sell or donate</span></div><div id="ub"></div></section></div>`;
  const ub = U.lots.filter(l => l.state === "under21").map(l => ({ ...l, expires: String(l.expires).slice(0, 10) }));
  dataTable(host.querySelector("#ub"), { rows: ub, noun: "lots", sort: "expires", page: 10,
    filters: [{ key: "i", type: "select", label: "Item", options: [...new Set(ub.map(r => r.item))].map(i => [i, part(i)]), test: (r, v) => r.item === v }],
    cols: [{ key: "expires", label: "Expires", render: r => r.daysLeft <= 3 ? chip("serious", fd(r.expires)) : `<span class="tn">${fd(r.expires)}</span>`, csv: r => r.expires }, { key: "itemName", label: "Item", render: r => `${esc(r.itemName)}<div class="note">Lot ${esc(short(r.lot))}, ${esc(lotZone(r.lot))}</div>`, csv: r => r.itemName + " " + r.lot }, { key: "units", label: "Units", r: true, render: r => n0(r.units) }, { key: "value", label: "Value", r: true, render: r => usd(r.value), csv: r => r.value }] });
  bindTips(host);
}
function pickLot(host) {
  const list = [...new Set(M.lots.map(l => l.item))].map(i => ({ item: i, itemName: part(i) })).sort((a, b) => a.itemName < b.itemName ? -1 : 1);
  if (!list.length) { host.innerHTML = `<section class="panel"><div class="empty">No lots in stock.</div></section>`; return; }
  const cur = tab.lotItem && list.find(l => l.item === tab.lotItem) ? tab.lotItem : list[0].item;
  host.innerHTML = explain(`The lot to pick first for a shipment on ${fdw(NEXTWORK)}: in stock, not expired, and expiring after ${fdy(addDays(NEXTWORK, 21))} (21 days of shelf life on arrival); the earliest of those first, so good stock does not sit until it expires. The same rule as Monday's pick list. Give the units to pick and it lists the lots that cover them.${KEEP.how ? ` Called without asOf, the API counts from the data day, ${fdw(AS)}, as Task 2 asks: same lot, 3 more days left.` : ""}`) +
    `<section class="panel"><div class="ph" style="gap:12px;flex-wrap:wrap"><label class="field" style="flex:1;min-width:220px;max-width:420px">Item<select id="li">${list.map(l => `<option value="${l.item}"${l.item === cur ? " selected" : ""}>${esc(l.itemName)}</option>`).join("")}</select></label>
      <label class="field" style="width:160px">Units to pick<input id="lq" type="number" min="1" step="10" inputmode="numeric" placeholder="optional" value="${esc(tab.lotQty || "")}"></label></div><div id="lr"></div></section>`;
  const where = l => l.zoneName ? `${esc(l.zoneName)}` : "zone not recorded";
  const lotUrl = (item, q) => "/lots/next?item=" + encodeURIComponent(item) + "&asOf=" + NEXTWORK + (q ? "&qty=" + q : "");
  const draw = async () => {
    const item = host.querySelector("#li").value, qv = Math.round(+host.querySelector("#lq").value) || 0, q = qv > 0 ? qv : "", key = item + "|" + q, c = KEEP.cache.lot;
    tab.lotItem = item; tab.lotQty = q;
    if (!c[key]) {
      host.querySelector("#lr").innerHTML = `<div class="pb wait">Asking GET /lots/next for ${esc(part(item))}</div>`;
      try { c[key] = await call(lotUrl(item, q)); } catch (e) { host.querySelector("#lr").innerHTML = `<div class="pb bad">${esc(e.message)}</div>`; return; }
      if (!host.isConnected || host.querySelector("#li").value !== item) return;
    }
    const r = c[key], skipped = r.skipped || [];
    const REASON = { expired: "Expired", "too soon to ship": "Expires within 21 days", empty: "No units left" };
    const pick = r.pick || [];
    host.querySelector("#lr").innerHTML = `<div class="apiurl"><span class="tn">GET ${esc(API + lotUrl(item, q))}</span> <button class="inl" id="ljson">See the JSON answer</button><a class="inl" href="../api-docs/index.html" target="_blank" rel="noopener">API docs</a></div>` + (r.lot ? `<div class="lotcard">${icon("shelf", "good")}<div>${chip("good", "Pick this lot first")}<div class="big tn" style="margin-top:6px">${esc(part(item))}, expires ${fdy(r.lot.expirationDate)}</div><div class="muted">Lot ${esc(short(r.lot.lotId))}, ${n0(r.lot.quantity)} ${esc(String(r.lot.unit || "units").toLowerCase())}, ${r.lot.daysLeft} days left, in the ${where(r.lot)}</div></div></div>`
      : `<div class="lotcard">${icon("shelf", "crit")}<div>${chip("crit", "No lot can ship")}<div class="muted" style="margin-top:6px">Every lot in stock is expired or expires within 21 days.</div></div></div>`) +
      (q ? `<div class="ph" style="border-top:1px solid var(--line2)"><h2>Pick list for ${n0(q)} units</h2>${r.notCovered ? chip("crit", n0(r.notCovered) + " units not covered") : chip("good", "Covered")}</div>${pick.length ? tableHtml({ head: ["Lot", "Where", "Expires", "In the lot", "Take"], rows: pick.map(p => [short(p.lotId), p.zoneName || "-", fdy(p.expirationDate), n0(p.quantity), n0(p.take)]) }) : ""}` : "") +
      `<div class="facts"><div><span>Lots checked</span><b>${r.lotsChecked}</b></div><div><span>Skipped</span><b>${skipped.length}</b></div><div><span>Other lots that can ship</span><b>${r.otherUsableLots}</b></div></div>` +
      (skipped.length ? `<div class="ph" style="border-top:1px solid var(--line2)"><h2>Skipped, and why</h2></div>${tableHtml({ head: ["Lot", "Where", "Expires", "Units", "Reason"], rows: skipped.map(s => [short(s.lotId), s.zoneName || "-", fdy(s.expirationDate), n0(s.quantity), REASON[s.reason] || (s.reason[0].toUpperCase() + s.reason.slice(1))]) })}` : "") +
      `<div class="note" style="padding:10px 16px">The lot code is the start of its SCO inventory id; on the floor, find the lot by item and expiry date. Where a lot sits comes from its category until a move is marked in Humidity.</div>`;
  };
  host.addEventListener("click", e => { if (!e.target.closest("#ljson")) return; const item = host.querySelector("#li").value, qv = Math.round(+host.querySelector("#lq").value) || 0, r = KEEP.cache.lot[item + "|" + (qv > 0 ? qv : "")]; if (!r) return;
    const w = window.open("", "_blank"); if (!w) return toast("The browser blocked the new window."); w.document.write(`<!DOCTYPE html><title>GET ${esc(API + lotUrl(item, qv || ""))}</title><pre style="font:13px ui-monospace,monospace;white-space:pre-wrap">GET ${esc(API + lotUrl(item, qv || ""))}\n\n${esc(JSON.stringify(r, null, 2))}</pre>`); w.document.close(); });
  host.querySelector("#li").onchange = draw;
  let t = null; host.querySelector("#lq").oninput = () => { clearTimeout(t); t = setTimeout(draw, 400); };
  draw();
}

/* ===== How accurate ===== */
/* The chances of 90% and more, the ones Sam relies on; null when the backtest has none. */
const pct1 = p => (Math.round(p * 1000) / 10).toFixed(1) + "%";
function topBand(B) { return B.bands.find(b => b.from >= 0.9) || null; }
function renderAccuracy() {
  // Where it was furthest from the truth, among the groups with enough answers to tell.
  const B = D.backtest, N = B.nextWorkingDay, HO = B.heldOut || null, inDays = N.days === 1 ? "the next day" : `${N.days} days later`, H = D.health, top = topBand(B) || B.bands[B.bands.length - 1], gap = b => Math.abs(b.meanChance - b.cameTrue);
  const off = B.bands.filter(b => b.points >= 100).sort((a, b) => gap(b) - gap(a))[0] || top;
  main.innerHTML = head("How accurate is it?", "Before you trust a number, check how the same method did on the past.") + `
    <section class="panel mb"><div class="brief">
      <div class="line"><span class="n">1</span><div><b>Will it arrive by its expected day (ETA)? When Basket Odds said about ${pct(top.meanChance)}, it happened ${pct(top.cameTrue)} of the time.</b> We went back to ${B.cutoffs} past mornings: each one used only the data known that day, then we compared with what really arrived (${n0(B.questions)} questions on ${n0(B.shipments)} deliveries).</div></div>
      <div class="line"><span class="n">2</span><div><b>Will it be here by the next working day? The question behind Today's first sentence, asked of every truck on the road, overdue ones too.</b> At least one of the deliveries carrying a part was here ${inDays} in ${n0(N.anyOfPart.cameTrue * N.anyOfPart.questions)} of ${n0(N.anyOfPart.questions)} cases (${N.anyOfPart.fewest} to ${N.anyOfPart.most} deliveries a part, ${N.cutoffs} mornings). Trucks already past their ETA: said ${pct(N.overdue.meanChance)} on average, ${pct(N.overdue.cameTrue)} came (${n0(N.overdue.questions)} questions).${N.sameSupplier && N.sameSupplier.pairs ? ` Are one supplier's trucks late together? Two of them both missed the day in ${pct1(N.sameSupplier.bothMissed)} of the pairs, two of different suppliers in ${pct1(N.sameSupplier.otherBothMissed)}: so each truck counts on its own, and the parts of one truck come together.` : ""} ${N.anyOfPart.missed === 0 && N.anyOfPart.missUpTo != null ? ` No part was missed in these cases. That shows it was never wrong here, and says only that a miss is rarer than ${pct1(N.anyOfPart.missUpTo)} (95% sure), not how often a "99%" fails.` : ""}</div></div>
      <div class="line"><span class="n">3</span><div><b>${pct(B.skill)} better than a plain guess</b> that gives every delivery the usual on-time share (error score ${B.brier.toFixed(3)} vs ${B.brierPlainShare.toFixed(3)}; lower is better). Each supplier's own share scores ${B.brierSupplierShare.toFixed(3)}. Even the best single number, known only afterwards, scores ${B.brierHindsight.toFixed(3)}.</div></div>
      ${HO ? `<div class="line"><span class="n">4</span><div><b>On mornings it never learned from.</b> The checks above learn from every earlier morning, and we shaped the engine while looking at them. So the travel times were also learned once, on ${fdw(HO.learnedOn)}, frozen, and the ${HO.cutoffs} mornings after were asked with them: error score ${HO.brier.toFixed(3)}, against ${HO.brierSupplierShare.toFixed(3)} for each supplier's share and ${HO.brierHindsight.toFixed(3)} for the best single number known afterwards. A part had a delivery here ${inDays} in ${n0(HO.anyOfPart.cameTrue * HO.anyOfPart.questions)} of ${n0(HO.anyOfPart.questions)} cases; a single truck given 90% or more (${pct(HO.nextDaySure.meanChance)} on average) came ${pct(HO.nextDaySure.cameTrue)} of the time.</div></div>` : ""}
      <div class="line"><span class="n">${HO ? 5 : 4}</span><div><b>Where to be careful:</b> do not plan the day on one truck. ${N.sure.meanChance > N.sure.cameTrue ? `A single delivery given 90% or more to be here ${inDays} was told ${pct(N.sure.meanChance)} on average and came ${pct(N.sure.cameTrue)} of the time, too hopeful` : `A single delivery given 90% or more to be here ${inDays} came ${pct(N.sure.cameTrue)} of the time`}. On arriving by the ETA, it was furthest off when it said about ${pct(off.meanChance)}: ${pct(off.cameTrue)} came true, so it was too ${off.cameTrue > off.meanChance ? "cautious" : "hopeful"} there. These tests are about deliveries, not whole orders: treat "safe" as very likely, not certain.</div></div>
    </div></section>
    <div class="grid g-2">
      <section class="panel"><div class="ph"><h2>Arriving by the ETA: what we said vs what happened</h2><div class="legend"><span><i style="background:var(--s1);border-radius:50%"></i>Past answers, grouped</span><span><i class="dash" style="border-color:var(--ink3)"></i>Perfect</span></div></div><div class="pb"><div class="fig" id="cal" style="height:300px"></div><div class="note">A dot on the dashed line means the chance was right. Bigger dots stand for more answers.</div></div></section>
      <section class="panel"><div class="ph"><h2>Problems in the SCO data, and what we do</h2><span class="sub">${H.tables.length} tables checked every morning</span></div><div id="ht"></div></section></div>`;
  calibration(main.querySelector("#cal"));
  const rules = H.tables.flatMap(t => t.rules.map(r => ({ ...r, table: t.table.replace("SC_Data.", "") })));
  dataTable(main.querySelector("#ht"), { rows: rules, noun: "checks", sort: "breaking", dir: -1, page: 12,
    filters: [{ key: "b", type: "chips", label: "Rows", options: [["bad", "Has rows to fix"], ["ok", "Clean"]], test: (r, v) => v === "bad" ? r.breaking > 0 : !r.breaking }],
    cols: [{ key: "table", label: "Table" }, { key: "rule", label: "Check", nosort: true }, { key: "breaking", label: "Rows", r: true, render: r => r.breaking ? chip("warn", n0(r.breaking)) : chip("good", "0"), csv: r => r.breaking }],
    onRow: r => openDrawer(`${dhead(r.breaking ? chip("warn", n0(r.breaking) + " rows") : chip("good", "Clean"), r.rule, r.table)}<div class="db"><div><h4>What Basket Odds does</h4><p style="margin:0">${esc(String(r.whatTheAppDoes))}</p></div></div>`) });
}

/* ===== History ===== */
function renderHistory() {
  main.innerHTML = head("History", "Every decision, who made it, when it was saved (your clock), with the note and the SCO issue it opened. Nothing is deleted.") + `<section class="panel" id="hx"></section>`;
  // A day of demo decisions runs past 30 rows: show them all at once, so undoing never hides behind "Show more".
  dataTable(main.querySelector("#hx"), { rows: history, noun: "decisions", sort: "at", dir: -1, page: 200,
    filters: [{ key: "q", type: "search", label: "Search", test: (h, v) => (h.what + " " + h.note + " " + h.uid).toLowerCase().includes(v.toLowerCase()) },
      { key: "k", type: "chips", label: "Kind", options: Object.entries(KIND).filter(([k]) => history.some(h => h.kind === k)), test: (h, v) => h.kind === v },
      { key: "by", type: "select", label: "Who", options: [...new Set(history.map(h => h.by))].map(b => [b, b]), test: (h, v) => h.by === v }],
    cols: [{ key: "at", label: "When", sortv: h => h.ts, render: h => (t => `<span class="tn nw">${esc(agoDay(t) ? agoDay(t) + " at " + hm(t) : hm(t))}</span>`)(h.a ? h.a.decidedAt : h.o.createdAt), csv: h => h.at }, { key: "what", label: "Decision", render: h => `<b>${esc(h.what)}</b>${h.note ? `<div class="note">${esc(h.note)}</div>` : ""}`, csv: h => h.what },
      { key: "status", label: "Status", render: h => chip(h.status === "rejected" || h.status === "cancelled" ? "info" : "good", h.status[0].toUpperCase() + h.status.slice(1)), csv: h => h.status }, { key: "by", label: "Who", hide: true },
      { key: "issue", label: "SCO issue", hide: true, render: h => `<span class="tn muted">${esc(h.issue || "")}</span>`, csv: h => h.issue }],
    onRow: h => h.a ? actionDrawer(h.a) : orderDrawer(h.o),
    empty: "No decisions yet." });
}
/* One decision with its audit trail; undo while SCO has not acted on it yet. */
async function actionDrawer(a) {
  if (!a) return;
  const tone = a.status === "rejected" || a.status === "cancelled" || a.status === "withdrawn" ? "info" : "good";
  const canUndo = CAN && (a.status === "approved" || a.status === "rejected" || ((a.kind === "chase" || a.kind === "task" || a.kind === "humidity") && a.status === "done"));
  openDrawer(`${dhead(chip(tone, a.status[0].toUpperCase() + a.status.slice(1)), whatOf(a), `${KIND[a.kind] || a.kind}, decided by ${a.decidedBy} ${whenAt(a.decidedAt)}`)}
    <div class="db">${a.kind === "buy" ? statsHtml([["Units", n0(a.units), part(a.item)], ["Order by", a.orderBy ? fd(a.orderBy) : "-", sup(a.supplier)], ["Arrives by", a.arriveBy ? fd(a.arriveBy) : "-", "9 in 10 deliveries"], ["Value", usd(a.value || 0), "at the average price paid"]]) : ""}
      ${a.effect && a.kind !== "task" ? `<div><h4>Effect measured when it was decided</h4><p style="margin:0">${esc(fixText(a.effect))}</p></div>` : ""}
      ${a.note ? `<div><h4>Note</h4><p style="margin:0">${esc(a.note)}</p></div>` : ""}
      <div><h4>Trail</h4><div id="trail" class="wait">Reading the trail</div></div>
      <div class="note">${a.scoIssue ? "SCO issue " + esc(a.scoIssue) : "Audit record " + esc(a.uid)}. ${a.purchaseOrderLine ? "Purchase order line " + esc(a.purchaseOrderLine) + "." : ""}</div></div>
    ${canUndo ? `<div class="df"><textarea id="note" placeholder="Why undo it? It goes to History${a.scoIssue ? " and to SCO issue " + esc(a.scoIssue) : ""}."></textarea><div class="acts"><button class="btn" id="undo">${a.kind === "chase" ? "Undo the call" : a.kind === "task" ? "Untick it" : a.kind === "humidity" ? "Untick it: open the SCO issue again" : inSco(a) ? "Cancel it: take the order out of SCO" : a.status === "approved" ? "Cancel the approval" : "Withdraw the rejection"}</button></div></div>` : ""}`, dr => {
    const u = dr.querySelector("#undo");
    if (u) u.onclick = () => { const n = dr.querySelector("#note"); if (!n.value.trim()) { n.style.borderColor = "var(--crit)"; n.placeholder = "Write why first: it goes to History."; n.focus(); return; } u.disabled = true; post("/actions/" + encodeURIComponent(a.uid) + "/undo", { note: n.value.trim() }, () => toast(a.kind === "chase" ? "Call undone; the delivery has its old ETA in SCO again." : a.kind === "task" ? "Unticked; the line is open again on Today." : a.kind === "humidity" ? "Unticked; SCO issue " + (a.scoIssue || a.ref) + " is open again and moved lots are back in their zone." : inSco(a) ? "Cancelled: its purchase order is out of SCO." : a.status === "approved" ? "Approval cancelled; it counts as not bought again." : "Rejection withdrawn; the suggestion is open again.")); };
  });
  try {
    const one = await call("/actions/" + encodeURIComponent(a.uid));
    const t = drawer.querySelector("#trail");
    if (t) { t.className = ""; t.innerHTML = tableHtml({ head: ["When", "Status", "Who", "What"], rows: (one.history || []).map(e => [when(e.at), (e.from ? e.from + " to " : "") + (e.to || ""), who(e.by) || "", fixText(e.note || "") || ({ done: "Ticked off", approved: "Approved", rejected: "Rejected", cancelled: "Undone", withdrawn: "Withdrawn", proposed: "Proposed", executed: "Written to SCO" }[e.to] || "-")]) }); }
  } catch (e) { const t = drawer.querySelector("#trail"); if (t) t.textContent = e.message; }
}

/* ---------- charts ---------- */
function sized(host, draw) { if (host._ro) host._ro.disconnect(); host._ro = new ResizeObserver(() => { if (host.isConnected && host.clientWidth > 120 && host.clientHeight > 80) draw(host.clientWidth, host.clientHeight); }); host._ro.observe(host); }
function niceStep(max) { const raw = Math.max(1, max) / 4, p = 10 ** Math.floor(Math.log10(raw)); return [1, 2, 2.5, 5, 10].map(k => k * p).find(s => s >= raw); }
function weeks(host) {
  sized(host, (W, H) => {
    const m = { l: 44, r: 8, t: 8, b: 24 }, ws = D.weeks, max = Math.max(...ws.map(w => w.planned)), st = niceStep(max), top = Math.ceil(max / st) * st;
    const y = v => m.t + (H - m.t - m.b) * (1 - v / top), bw = (W - m.l - m.r) / ws.length;
    let g = "";
    for (let v = 0; v <= top; v += st) g += `<line x1="${m.l}" x2="${W - m.r}" y1="${y(v)}" y2="${y(v)}" stroke="var(${v ? "--line2" : "--line"})"/><text x="${m.l - 6}" y="${y(v) + 4}" text-anchor="end">${n0(v)}</text>`;
    ws.forEach((w, i) => {
      const wd = Math.min(56, bw * 0.62), x = m.l + i * bw + (bw - wd) / 2; let base = 0;
      [["onTime", "--s1"], ["late", "--s2"], ["never", "--s3"]].forEach(([k, c]) => { const v = w[k]; if (v <= 0.5) return; const y0 = y(base), y1 = y(base + v); base += v; g += `<rect x="${x}" y="${y1 + 1}" width="${wd}" height="${Math.max(0, y0 - y1 - 2)}" rx="3" fill="var(${c})"/>`; });
      g += `<rect x="${m.l + i * bw}" y="${m.t}" width="${bw}" height="${H - m.t - m.b}" fill="transparent" data-tip="${esc(`<b>Week of ${fd(w.week)}</b>${n0(w.planned)} planned<br>${n0(w.onTime)} on time, ${n0(w.late)} late, ${n0(w.never)} no parts`)}"/>`;
      if (W > 520 || i % 2 === 0) g += `<text x="${x + wd / 2}" y="${H - 6}" text-anchor="middle">${fd(w.week)}</text>`;
    });
    host.innerHTML = `<svg role="img" aria-label="Demand plan baskets per week">${g}</svg>`; bindTips(host);
  });
}
async function curveFor(item, host) {
  const c = KEEP.cache.byDay;
  if (!c[item]) {
    host.innerHTML = `<div class="wait" style="padding:8px">Reading GET /buy?item=${esc(item)}</div>`;
    try { c[item] = (await call("/buy?item=" + encodeURIComponent(item))).byDay || []; } catch (e) { host.textContent = e.message; return; }
  }
  if (host.isConnected && c[item].length) curve(host, c[item]); else if (host.isConnected) host.textContent = "No day by day view for this part.";
}
function curve(host, byDay) {
  sized(host, (W, H) => {
    let cum = 0; const pts = byDay.map(r => ({ d: r.day, due: (cum += r.due), arr: r.stillToArriveWith90 }));
    const m = { l: 48, r: 8, t: 8, b: 22 }, max = Math.max(...pts.map(p => Math.max(p.due, p.arr))), st = niceStep(max), top = Math.ceil(max / st) * st;
    const t0 = dt(pts[0].d), t1 = dt(pts[pts.length - 1].d), x = s => m.l + (W - m.l - m.r) * (dt(s) - t0) / (t1 - t0), y = v => m.t + (H - m.t - m.b) * (1 - v / top);
    let g = "";
    for (let v = 0; v <= top; v += st) g += `<line x1="${m.l}" x2="${W - m.r}" y1="${y(v)}" y2="${y(v)}" stroke="var(${v ? "--line2" : "--line"})"/><text x="${m.l - 6}" y="${y(v) + 4}" text-anchor="end">${n0(v)}</text>`;
    pts.forEach((p, i) => { if (i % 14 === 0) g += `<text x="${x(p.d)}" y="${H - 4}" text-anchor="middle">${fd(p.d)}</text>`; });
    const path = k => pts.map((p, i) => (i ? "L" : "M") + x(p.d).toFixed(1) + "," + y(p[k]).toFixed(1)).join("");
    g += `<path d="${path("due")}" fill="none" stroke="var(--s1)" stroke-width="2"/><path d="${path("arr")}" fill="none" stroke="var(--s2)" stroke-width="2"/>`;
    pts.forEach(p => g += `<rect x="${x(p.d) - 4}" y="${m.t}" width="8" height="${H - m.t - m.b}" fill="transparent" data-tip="${esc(`<b>${fdw(p.d)}</b>${n0(p.due)} due so far<br>${n0(p.arr)} still to arrive`)}"/>`);
    host.innerHTML = `<svg role="img" aria-label="Units due and still to arrive">${g}</svg>`; bindTips(host);
  });
}
function calibration(host) {
  sized(host, (W, H) => {
    const m = { l: 52, r: 12, t: 10, b: 36 }, S2 = Math.min(W - m.l - m.r, H - m.t - m.b), x = v => m.l + S2 * v, y = v => m.t + S2 * (1 - v), maxP = Math.max(...D.backtest.bands.map(b => b.points));
    let g = "";
    for (let v = 0; v <= 1.001; v += 0.25) g += `<line x1="${m.l}" x2="${m.l + S2}" y1="${y(v)}" y2="${y(v)}" stroke="var(${v ? "--line2" : "--line"})"/><text x="${m.l - 6}" y="${y(v) + 4}" text-anchor="end">${pct(v)}</text><text x="${x(v)}" y="${m.t + S2 + 16}" text-anchor="middle">${pct(v)}</text>`;
    g += `<text x="${m.l + S2 / 2}" y="${m.t + S2 + 32}" text-anchor="middle">What Basket Odds said</text><text transform="translate(12 ${m.t + S2 / 2}) rotate(-90)" text-anchor="middle">What happened</text><line x1="${x(0)}" y1="${y(0)}" x2="${x(1)}" y2="${y(1)}" stroke="var(--ink3)" stroke-dasharray="4 4"/>`;
    D.backtest.bands.forEach(b => { const r = 5 + 7 * Math.sqrt(b.points / maxP); g += `<circle cx="${x(b.meanChance)}" cy="${y(b.cameTrue)}" r="${r}" fill="var(--s1)" stroke="var(--panel)" stroke-width="2"/><circle cx="${x(b.meanChance)}" cy="${y(b.cameTrue)}" r="${Math.max(r, 14)}" fill="transparent" data-tip="${esc(`<b>Said ${pct(b.from)} to ${pct(b.to)}</b>On average said ${pct(b.meanChance)}, happened ${pct(b.cameTrue)}<br>${n0(b.points)} answers`)}"/>`; });
    host.innerHTML = `<svg role="img" aria-label="Chance given versus share that came true">${g}</svg>`; bindTips(host);
  });
}

/* ---------- boot ---------- */
const PAGES = { today: renderToday, inbound: renderInbound, simulator: renderSimulator, orders: renderOrders, purchases: renderPurchases, suppliers: renderSuppliers, humidity: renderHumidity, expiry: renderExpiry, accuracy: renderAccuracy, history: renderHistory };
function render() {
  renderNav(); PAGES[page]();
  const g = groupOf(page);
  if (g) main.insertAdjacentHTML("afterbegin", `<div class="sib" role="tablist">${g.map(([id, label]) => `<button role="tab" data-go="${id}" aria-selected="${id === page}">${label}</button>`).join("")}</div>`);
  tourBar();
  bindTips(main); bindGo(main);
}
const SELF = {
  render, closeDrawer: leaveDrawer, walkOn,
  hash: () => { const h = location.hash.slice(1); if (PAGES[h] && h !== page) go(h); },
  openDock: () => { const c = walkAt(); if (c && c.line && /\|receive$/.test(c.line.key)) openLine(c.line); else dockDrawer(dayFacts()); },
  /* What SCO did with the choice, before the next line. */
  showChosen: (key, title, issue, r) => openDrawer(`${r.status === "done" ? dhead(chip("good", "SCO carried it out"), title, "SCO issue " + issue + ", closed") : dhead(chip("warn", "SCO has not answered yet"), title, "SCO issue " + issue)}<div class="db">
      <div><h4>You chose</h4><p style="margin:0"><b>${esc(r.name)}</b></p></div><div><h4>What was done</h4><p style="margin:0">${r.status === "done" ? esc(String(r.result).replace(/\d{4}-\d\d-\d\d/g, fd)) : "Nothing yet: SCO took your choice and has not carried it out. Reload the data in a minute; if the line is still open, decide it again."}</p></div>
      ${r.status === "done" ? `<p class="note" style="margin:0">It is in History with your name. Undo it there and SCO opens the issue again with new options.</p>` : ""}</div>
    <div class="df">${walkAt() ? "" : `<div class="acts"><button class="btn" id="fin">Close</button>${nextOpen(key) ? `<button class="btn pri" id="next">Next</button>` : ""}</div>`}</div>`,
    dr => { const f = dr.querySelector("#fin"), x = dr.querySelector("#next"); if (f) f.onclick = leaveDrawer; if (x) x.onclick = () => SELF.openNext(key); }),
  openNext: key => { if (walkAt()) return walkOn(); const n = nextOpen(key); if (n) openItem(n); else leaveDrawer(); },
};
const start = location.hash.slice(1);
if (PAGES[start]) page = start;
if (!PAGES[page]) page = "today";
KEEP.page = page;
render();
return SELF;
}
