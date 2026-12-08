{
const $ = s => document.querySelector(s), $$ = s => gsap.utils.toArray(s);
const SIG = {
  Network: ["Wi-Fi / mobile", "2G–5G", "signal dBm", "cell towers", "operator", "roaming", "SIM", "airplane mode", "Wi-Fi strength", "country"],
  Motion: ["moving", "activity", "acceleration", "gyroscope", "compass", "fall impact", "pressure", "floor", "in pocket"],
  Location: ["latitude", "longitude", "accuracy", "altitude", "speed", "heading", "time in place", "GPS fix"],
  Device: ["screen on", "unlocked", "ringer", "Bluetooth", "call state", "uptime", "ambient light"],
  Battery: ["level", "charging", "source", "temperature", "voltage", "health"],
  Safety: ["fake GPS", "location off", "permission revoked", "SOS"]
};
const HOURS = [12, 12, 12, 12, 12, 12, 12, 30, 180, 30, 30, 30, 30, 60, 30, 30, 30, 30, 180, 30, 30, 30, 30, 12];
const SEGS = [[0, 12, 20, "Moving · 20 s", "m"], [12, 27, 120, "Stopped · 2 min", "s"], [27, 48, 300, "Still · 5 min", "z"], [48, 60, 20, "Moving · 20 s", "m"]];
const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const rnd = n => Array.from(crypto.getRandomValues(new Uint8Array(n)), v => B64[v & 63]).join("");
const fmt = n => Math.round(n).toLocaleString("en");
const hh = h => String(h).padStart(2, "0") + ":00";

const ICONS = [
  '<rect x="10" y="22" width="28" height="20" rx="4"/><path d="M16 22v-6a8 8 0 0 1 16 0v6M24 30v5"/>',
  '<rect x="6" y="8" width="26" height="20" rx="3"/><path d="M6 24l7-7 6 6 4-4 9 9"/><circle cx="25" cy="14" r="2"/><path d="M30 38v-2M34 40v-6M38 42v-10M42 39v-4"/>',
  '<circle cx="14" cy="10" r="3"/><circle cx="24" cy="10" r="3"/><circle cx="34" cy="10" r="3"/><circle cx="14" cy="20" r="3"/><circle cx="24" cy="20" r="3"/><circle cx="34" cy="20" r="3"/><circle cx="14" cy="30" r="3"/><circle cx="24" cy="30" r="3"/><circle cx="34" cy="30" r="3"/><circle cx="24" cy="40" r="3"/>',
  '<path d="M6 14h36v6a4 4 0 0 0 0 8v6H6v-6a4 4 0 0 0 0-8z"/><path d="M24 18l2 4.2 4.6.6-3.3 3.2.8 4.6-4.1-2.2-4.1 2.2.8-4.6-3.3-3.2 4.6-.6z"/>',
  '<path d="M24 42s12-11 12-21a12 12 0 0 0-24 0c0 10 12 21 12 21z"/><circle cx="24" cy="21" r="4"/><path d="M8 12a20 20 0 0 1 6-6M40 12a20 20 0 0 0-6-6"/>',
  '<path d="M4 26h9l4-10 6 20 5-14 3 4h13"/><circle cx="24" cy="24" r="20"/>',
  '<rect x="6" y="15" width="32" height="18" rx="4"/><path d="M42 21v6M24 18l-5 7h7l-5 7"/>',
  '<path d="M14 36h20a8 8 0 0 0 1-15.9A11 11 0 0 0 14 22a7 7 0 0 0 0 14z"/><path d="M8 8l32 32"/>'
];
$$("article").forEach((a, i) => a.querySelector("em").insertAdjacentHTML("afterend", `<svg class="ico" viewBox="0 0 48 48" aria-hidden="true">${ICONS[i]}</svg>`));

const NEVER = ["Messages", "Contacts", "Photos", "Microphone", "Camera", "Browsing", "Keystrokes"];
const groups = [...Object.entries(SIG), ["Never collected", NEVER]], deck = $(".deck");
$(".rail").innerHTML = groups.map(([k, v]) => `<li><span>${k}</span><b>${v === NEVER ? "0" : v.length}</b><i></i></li>`).join("");
$(".stage").innerHTML = groups.map(([k, v], i) => `<div class="panel${v === NEVER ? " no" : ""}">
  <p class="kick">${v === NEVER ? "Never read or collected" : `0${i + 1} / 06 · ${v.length} signals`}</p><h3>${k}</h3>
  <ul>${v.map(f => `<li>${f}</li>`).join("")}</ul></div>`).join("");
$("#total").textContent = $("#total").dataset.n = Object.values(SIG).flat().length;

const cum = HOURS.reduce((a, v) => [...a, a.at(-1) + v], [0]);
$(".save").textContent = $(".save").dataset.n = Math.round((1 - cum.at(-1) / 4320) * 100);

const P = (pts, X, Y) => pts.map(([x, y], i) => `${i ? "L" : "M"}${(x / X * 1000).toFixed(1)} ${(100 - y / Y * 100).toFixed(2)}`).join("");
const chart = (fig, { X, Y, xt, yt, series, band, notes = [], tip }) => {
  const plot = fig.querySelector(".plot"), pos = (x, y) => `left:${x / X * 100}%;bottom:${y / Y * 100}%`;
  plot.innerHTML = `<svg viewBox="0 0 1000 100" preserveAspectRatio="none" aria-hidden="true">
    ${yt.map(([v]) => `<path class="grid" d="M0 ${100 - v / Y * 100}H1000"/>`).join("")}
    ${band ? `<rect class="band" x="${band[0] / X * 1000}" width="${(band[1] - band[0]) / X * 1000}" height="100"/>` : ""}
    ${series.map(s => (s.area ? `<path class="area" d="${P(s.d, X, Y)}V100H0Z"/>` : "") + `<path class="ln ${s.c}" d="${P(s.d, X, Y)}"/>`).join("")}
  </svg>${yt.map(([v, t]) => `<span class="yt" style="bottom:${v / Y * 100}%">${t}</span>`).join("")}
  ${series.map(s => `<span class="lab" data-x="1" style="bottom:${s.d.at(-1)[1] / Y * 100}%">${s.label}</span>`).join("")}
  ${notes.map(([x, y, t, c = ""]) => `<span class="mark ${c}" data-x="${x / X}" style="${pos(x, y)}">${t}</span>`).join("")}
  <i class="cross"></i><div class="tip"></div>`;
  fig.querySelector(".xax").innerHTML = xt.map(t => `<span>${t}</span>`).join("");
  const cross = plot.querySelector(".cross"), tp = plot.querySelector(".tip");
  const show = f => {
    cross.style.left = tp.style.left = f * 100 + "%";
    tp.style.setProperty("--f", f);
    tp.innerHTML = tip(f);
    plot.classList.add("hov");
  };
  plot.addEventListener("pointermove", e => { const r = plot.getBoundingClientRect(); show(Math.min(1, Math.max(0, (e.clientX - r.left) / r.width))); });
  plot.addEventListener("pointerleave", () => plot.classList.remove("hov"));
  return show;
};

const showDay = chart($("#day"), {
  X: 24, Y: 4800, xt: [0, 6, 12, 18, 24].map(hh), yt: [0, 1, 2, 3, 4].map(k => [k * 1000, k ? k + "k" : "0"]),
  series: [{ d: [[0, 0], [24, 4320]], c: "b", label: "Fixed 20 s · 4,320" }, { d: cum.map((v, h) => [h, v]), c: "a", area: true, label: `SMCP · ${fmt(cum.at(-1))}` }],
  notes: [[15, 1300, `−${$(".save").dataset.n}%`, "big"]],
  tip: f => { const h = Math.round(f * 24); return `<b>${hh(h)}</b> SMCP ${fmt(cum[h])} · Fixed ${fmt(h * 180)}`; }
});

const Q = [];
for (let m = 0, q = 0; m <= 240; m++) {
  if (m === 180) { Q.push([180, q], [180.5, q - 200], [181, 0]); q = 3; continue; }
  if ((m < 60 || m > 180) && m && m % 3 === 0) { Q.push([m, q]); q = 0; }
  Q.push([m, q]);
  q += 3;
}
const showQueue = chart($("#queue"), {
  X: 240, Y: 400, xt: ["0 h", "1 h", "2 h", "3 h", "4 h"], yt: [0, 100, 200, 300, 400].map(v => [v, v]), band: [60, 180],
  series: [{ d: Q, c: "a", area: true, label: "" }],
  notes: [[120, 380, "No signal · queued, encrypted", "c"], [180, 250, "Back online · 2 batches", "r"]],
  tip: f => { const m = Math.round(f * 240), v = Q.findLast(p => p[0] <= m)[1], off = m >= 60 && m < 180; return `<b>${m} min</b> ${off ? "Offline" : "Online"} · ${fmt(v)} waiting`; }
});

const T = SEGS.flatMap(([a, b, s]) => { const r = []; for (let t = a * 60; t < b * 60; t += s) r.push(t); return r; });
const hour = $("#hour"), cnt = hour.querySelector(".n");
hour.querySelector(".states").innerHTML = SEGS.map(([a, b, , l, c]) => `<div class="seg ${c}" style="left:${a / 60 * 100}%;width:${(b - a) / 60 * 100}%"><span>${l}</span></div>`).join("");
hour.querySelector(".tk").setAttribute("d", T.map(t => `M${t} 0V100`).join(""));
hour.querySelector(".xax").innerHTML = [0, 10, 20, 30, 40, 50, 60].map(m => `<span>${m} min</span>`).join("");
cnt.textContent = T.length;

gsap.registerPlugin(ScrollTrigger);
const mm = gsap.matchMedia(), ease = { duration: 1.2, ease: "power3.out" };
const st = (trigger, o) => ({ trigger, start: "top 80%", ...o });
const STORY = {
  flow: [[0, "Your phone takes a reading: where it is, battery, signal."], [0.25, "Before it leaves, it's sealed with the guardian's public key. Now it's just noise."], [0.5, "The server stores it, but holds no key. It can't read a single byte."], [0.75, "Only the guardian's phone has the private key that opens it."]],
  day: [[0, "Midnight. You're asleep, so the phone checks in only every 5 minutes."], [0.3, "Morning commute. You're moving, so it samples every 20 seconds."], [0.38, "At work and mostly still. Every 2 minutes is plenty."], [0.74, "Evening commute. Fast sampling again while you move."], [0.8, "Back home. It winds down for the night."], [0.96, `The whole day: ${fmt(cum.at(-1))} readings instead of 4,320. ${$(".save").dataset.n}% less work for your battery.`]],
  queue: [[0, "Online. Readings upload in small batches every 3 minutes."], [0.25, "Signal lost. Readings keep coming, sealed and stored on the phone."], [0.5, "Still offline. Up to 7 days of readings can wait safely."], [0.75, "Back online. Everything uploads in batches of 200, in seconds."], [0.8, "Nothing lost. The server drops any duplicate retries."]],
  speed: [[0, "You tap send."], [0.35, "It's sealed on your phone and relayed by the server…"], [0.75, "…and it's on the guardian's screen. About 320 ms on average."]]
};
const narrator = (box, steps) => {
  let cur = -1;
  box.textContent = steps[0][1];
  return v => {
    const i = steps.findLastIndex(s => v >= s[0]);
    if (i === cur) return;
    cur = i;
    box.textContent = steps[i][1];
    box.classList.remove("pop");
    void box.offsetWidth;
    box.classList.add("pop");
  };
};
const scrub = (el, fn, end = "+=120%") => {
  const p = { v: 0 };
  gsap.to(p, { v: 1, ease: "none", onUpdate: () => fn(p.v), scrollTrigger: { trigger: el, start: "center center", end, pin: true, scrub: 0.6 } });
};
const draw = (svg, scrollTrigger) => {
  const els = svg.querySelectorAll("*");
  els.forEach(e => e.setAttribute("pathLength", 1));
  gsap.fromTo(els, { strokeDasharray: 1, strokeDashoffset: 1 }, { strokeDashoffset: 0, duration: 0.7, ease: "power2.out", stagger: 0.03, scrollTrigger });
};

mm.add("(min-width: 900px) and (prefers-reduced-motion: no-preference)", () => {
  const t = $(".track"), d = () => t.scrollWidth - innerWidth;
  const hz = gsap.to(t, { x: () => -d(), ease: "none", scrollTrigger: { trigger: ".features", pin: true, scrub: 1, end: () => "+=" + d(), invalidateOnRefresh: true } });
  $$(".ico").forEach(s => draw(s, { trigger: s, containerAnimation: hz, start: "left 100%" }));
});

mm.add("(max-width: 899px) and (prefers-reduced-motion: no-preference)", () => {
  $$(".track>*").forEach(el => gsap.from(el, { ...ease, opacity: 0, y: 48, scrollTrigger: st(el) }));
  $$(".ico").forEach(s => draw(s, st(s, { start: "top 95%" })));
});

mm.add("(prefers-reduced-motion: no-preference)", () => {
  gsap.to(".bar", { scaleX: 1, ease: "none", scrollTrigger: { start: 0, end: "max", scrub: true } });
  gsap.from(".line>span", { yPercent: 110, duration: 1.2, ease: "expo.out", stagger: 0.12 });
  gsap.from(".fade", { opacity: 0, y: 24, duration: 1, delay: 0.5, stagger: 0.12 });

  $$(".say").forEach(el => {
    el.replaceChildren(...el.textContent.trim().split(/\s+/).flatMap(w => {
      const s = document.createElement("span");
      s.textContent = w;
      return [s, " "];
    }));
    gsap.fromTo(el.querySelectorAll("span"), { opacity: 0.12 }, { opacity: 1, stagger: 0.1, scrollTrigger: st(el, { start: "top 85%", end: "bottom 45%", scrub: true }) });
  });

  $$("[data-n]").forEach(el => gsap.from(el, { textContent: 0, duration: 1.6, ease: "power2.out", snap: { textContent: 1 }, scrollTrigger: st(el) }));
  $$(".kpis, .stats").forEach(k => gsap.from(k.children, { ...ease, opacity: 0, y: 32, stagger: 0.1, scrollTrigger: st(k) }));

  const rail = $$(".rail li"), panels = $$(".panel"), cnt = $(".cnt b"), N = groups.length;
  const before = groups.map((_, i) => groups.slice(0, i).filter(g => g[1] !== NEVER).reduce((a, g) => a + g[1].length, 0));
  deck.classList.add("live");
  scrub(deck, v => {
    const x = Math.min(N - 0.001, v * N), i = Math.floor(x), f = x - i, chips = panels[i].querySelectorAll("li");
    const k = Math.min(chips.length, Math.ceil(f * 1.3 * chips.length));
    panels.forEach((p, j) => p.classList.toggle("on", j === i));
    chips.forEach((c, j) => { c.classList.toggle("in", j < k); c.classList.toggle("new", j === k - 1 && k < chips.length); });
    rail.forEach((r, j) => { r.classList.toggle("on", j === i); r.classList.toggle("done", j < i); r.style.setProperty("--f", j < i ? 1 : j === i ? Math.min(1, f * 1.3) : 0); });
    cnt.textContent = before[i] + (groups[i][1] === NEVER ? 0 : k);
  }, "+=" + N * 50 + "%");

  const pipe = $(".pipe"), sts = $$(".st"), cts = $$(".ct"), dot = $(".dot"), out = $(".st:last-child code"), plain = out.textContent;
  const tellFlow = narrator($(".flow .story-line"), STORY.flow);
  pipe.classList.add("anim");
  scrub(".flow", v => {
    const i = Math.min(3, Math.floor(v * 4));
    tellFlow(v);
    sts.forEach((x, j) => x.classList.toggle("on", j <= i));
    dot.style.transform = `translateX(calc(${v} * (100cqw - 9px)))`;
    if (i > 0 && i < 3) cts.forEach(c => c.textContent = rnd(32));
    out.textContent = i === 3 ? plain : "waiting for the guardian's key…";
  }, "+=100%");

  const p = { v: 0 }, svg = hour.querySelector("svg"), ph = hour.querySelector(".ph");
  gsap.from(".seg", { scaleX: 0, transformOrigin: "left", duration: 0.8, ease: "power3.out", stagger: 0.15, scrollTrigger: st(hour) });
  gsap.to(p, {
    v: 1, ease: "none",
    onUpdate: () => { svg.style.clipPath = `inset(0 ${100 - p.v * 100}% 0 0)`; ph.style.left = p.v * 100 + "%"; cnt.textContent = T.filter(t => t <= p.v * 3600).length; },
    scrollTrigger: { trigger: hour, start: "center center", end: "+=120%", pin: true, scrub: 0.6 }
  });

  [[$("#day"), showDay, STORY.day], [$("#queue"), showQueue, STORY.queue]].forEach(([f, show, story]) => {
    const svg = f.querySelector("svg"), marks = f.querySelectorAll(".lab, .mark"), tell = narrator(f.querySelector(".story-line"), story);
    scrub(f, v => {
      tell(v);
      svg.style.clipPath = `inset(0 ${100 - v * 100}% 0 0)`;
      marks.forEach(m => m.classList.toggle("off", v < m.dataset.x * 0.97));
      show(v);
    });
  });

  const val = $(".val"), lms = $(".lms"), tellSpeed = narrator($(".lat .story-line"), STORY.speed);
  scrub(".lat", v => {
    tellSpeed(v);
    val.style.strokeDashoffset = 100 - 32 * v;
    lms.textContent = Math.round(320 * v);
  }, "+=80%");
  const pulse = gsap.timeline({ repeat: -1, repeatDelay: 0.9, paused: true })
    .fromTo(".wire i", { scaleX: 0, opacity: 1 }, { scaleX: 1, duration: 0.32, ease: "none" })
    .to(".wire i", { opacity: 0, duration: 0.4 });
  ScrollTrigger.create({ trigger: ".ping", onToggle: t => t.isActive ? pulse.play() : pulse.pause() });

  gsap.from(".cta .btn", { opacity: 0, y: 20, duration: 1, scrollTrigger: st(".cta .btn") });
  ScrollTrigger.sort();
});
}
