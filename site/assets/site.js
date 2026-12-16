// Parity site: theme switch, screenshot swap, screen tabs, copy buttons, motion and cursor effects. No tracking, no network calls.
(function () {
  var root = document.documentElement;
  var media = window.matchMedia("(prefers-color-scheme: dark)");

  function effective() {
    return root.dataset.theme || (media.matches ? "dark" : "light");
  }

  // Screenshots with a dark version follow the page's theme, including the manual switch.
  function swapShots() {
    var dark = effective() === "dark";
    document.querySelectorAll("img[data-darksrc]").forEach(function (img) {
      var src = img.parentNode.querySelector("source[data-dark]");
      if (src) src.remove();
      var want = dark ? img.dataset.darksrc : img.dataset.light;
      if (img.getAttribute("src") !== want) img.setAttribute("src", want);
    });
    var meta = document.querySelectorAll('meta[name="theme-color"]');
    meta.forEach(function (m) { m.setAttribute("content", dark ? "#121417" : "#EEF3F8"); });
  }

  document.getElementById("theme").addEventListener("click", function () {
    var next = effective() === "dark" ? "light" : "dark";
    root.dataset.theme = next;
    try { localStorage.setItem("parity-theme", next); } catch (e) {}
    swapShots();
  });
  media.addEventListener("change", function () { if (!root.dataset.theme) swapShots(); });
  swapShots();

  // Screen tabs
  var tabs = Array.prototype.slice.call(document.querySelectorAll('[role="tab"]'));
  function select(tab, focus) {
    tabs.forEach(function (t) {
      var on = t === tab;
      t.setAttribute("aria-selected", on ? "true" : "false");
      t.tabIndex = on ? 0 : -1;
      document.getElementById(t.getAttribute("aria-controls")).hidden = !on;
    });
    if (focus) tab.focus();
  }
  tabs.forEach(function (t, i) {
    t.tabIndex = i === 0 ? 0 : -1;
    t.addEventListener("click", function () { select(t, false); });
    t.addEventListener("keydown", function (e) {
      var d = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
      if (d) { e.preventDefault(); select(tabs[(i + d + tabs.length) % tabs.length], true); }
    });
  });

  // Copy buttons
  document.querySelectorAll(".copy").forEach(function (b) {
    b.addEventListener("click", function () {
      var text = b.parentNode.querySelector("code").innerText;
      var done = function () { b.textContent = "Copied"; setTimeout(function () { b.textContent = "Copy"; }, 1500); };
      if (navigator.clipboard) navigator.clipboard.writeText(text).then(done, function () {});
    });
  });
})();

// Motion: scroll reveals, scroll-linked hero, progress bar. Skipped when the reader prefers less motion.
(function () {
  var root = document.documentElement;
  var reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  var finePointer = window.matchMedia("(hover: hover) and (pointer: fine)").matches;

  if (root.classList.contains("motion")) {
    var sel = ".hero-icon, .eyebrow, .hero h1, .lede, .hero .cta, .meta, .chip, .head, .features .card, " +
      ".tabs, .tour-frame, .android-copy, .android-shots img, .steps .card, .privacy-copy, .facts li, " +
      ".req, .install, .build, .final-card, .caption";
    var items = Array.prototype.slice.call(document.querySelectorAll(sel));

    // Stagger: the hero plays in order; elsewhere siblings follow each other.
    var heroIndex = 0;
    items.forEach(function (el) {
      var d;
      if (el.closest(".hero")) { d = heroIndex++ * 110; }
      else {
        var sibs = Array.prototype.filter.call(el.parentNode.children, function (c) { return items.indexOf(c) !== -1; });
        d = Math.min(sibs.indexOf(el), 6) * 90;
      }
      el.style.setProperty("--d", d + "ms");
    });

    var io = new IntersectionObserver(function (entries) {
      entries.forEach(function (e) {
        if (!e.isIntersecting) return;
        var el = e.target;
        el.classList.add("shown");
        io.unobserve(el);
        var d = parseInt(el.style.getPropertyValue("--d"), 10) || 0;
        setTimeout(function () { el.classList.add("settled"); }, d + 1000);
      });
    }, { rootMargin: "0px 0px -8% 0px", threshold: 0.12 });
    items.forEach(function (el) { io.observe(el); });
    root.classList.add("motion-ready");
  }

  var bar = document.querySelector(".progress span");
  var showcase = document.querySelector(".showcase");
  var phone = document.querySelector(".phone-shot");
  var orbA = document.querySelector(".orb-a");
  var orbB = document.querySelector(".orb-b");
  var ticking = false;

  function onScroll() {
    ticking = false;
    var y = window.scrollY;
    var max = document.documentElement.scrollHeight - window.innerHeight;
    if (bar) bar.style.setProperty("--s", max > 0 ? Math.min(1, y / max).toFixed(4) : 0);
    if (reduce) return;
    var vh = window.innerHeight;
    if (showcase) {
      var top = showcase.getBoundingClientRect().top;
      var p = Math.max(0, Math.min(1, (vh - top) / (vh * 0.75)));
      showcase.style.setProperty("--p", p.toFixed(3));
    }
    if (y < vh * 1.6) {
      if (orbA) orbA.style.translate = "0 " + (y * 0.25).toFixed(1) + "px";
      if (orbB) orbB.style.translate = "0 " + (y * -0.12).toFixed(1) + "px";
      if (phone) phone.style.translate = "0 " + (y * -0.07).toFixed(1) + "px";
    }
  }
  function requestTick() { if (!ticking) { ticking = true; requestAnimationFrame(onScroll); } }
  window.addEventListener("scroll", requestTick, { passive: true });
  window.addEventListener("resize", requestTick);
  onScroll();

  // Cursor effects, only with a mouse or trackpad.
  if (!finePointer || reduce) return;

  // Light that follows the pointer across cards and chips.
  document.querySelectorAll(".card, .chip, .final-card, .tour-frame, .facts").forEach(function (el) {
    el.classList.add("spot");
    el.addEventListener("pointermove", function (e) {
      var r = el.getBoundingClientRect();
      el.style.setProperty("--mx", (e.clientX - r.left) + "px");
      el.style.setProperty("--my", (e.clientY - r.top) + "px");
    });
  });

  // Buttons lean toward the pointer.
  document.querySelectorAll(".pill, .round").forEach(function (el) {
    el.classList.add("magnet");
    el.addEventListener("pointermove", function (e) {
      var r = el.getBoundingClientRect();
      var x = (e.clientX - r.left - r.width / 2) / (r.width / 2);
      var yy = (e.clientY - r.top - r.height / 2) / (r.height / 2);
      el.style.transform = "translate(" + (x * 5).toFixed(1) + "px," + (yy * 4).toFixed(1) + "px)";
    });
    el.addEventListener("pointerleave", function () { el.style.transform = ""; });
  });

  // The hero screenshot tilts gently with the pointer.
  var mac = document.querySelector(".mac-shot");
  if (showcase && mac) {
    showcase.addEventListener("pointermove", function (e) {
      var r = showcase.getBoundingClientRect();
      var x = (e.clientX - r.left) / r.width - 0.5;
      var yy = (e.clientY - r.top) / r.height - 0.5;
      mac.style.setProperty("--ry", (x * 6).toFixed(2) + "deg");
      mac.style.setProperty("--rx", (yy * -5).toFixed(2) + "deg");
    });
    showcase.addEventListener("pointerleave", function () {
      mac.style.setProperty("--ry", "0deg");
      mac.style.setProperty("--rx", "0deg");
    });
  }
})();
