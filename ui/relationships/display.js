/* display.js - the look: which theme is on, and how big the page is drawn.
   The same rules as Kinship's, so both mods look and size alike (theme.css,
   docs/UI_THEME.md).

   THE THEME is <html data-theme="...">, one of theme.css's six. A theme
   changes colours only; an unknown name is taken as Hearth.

   THE SIZE. The page is designed at 1080 lines. Its root font size follows
   the screen's height (a 2160-line screen gets twice the size), times the
   player's Size, 70% to 160%; every length in theme.css and style.css is in
   rem, so the whole page follows. The roster's row height is measured here in
   px too (--row-h), because roster.js places its rows by it.

   Both are chosen in the window's settings (app.js, the gear) and kept by the
   DLL (native/src/UiPrefs.h), which sends them in every snapshot as
   settings.theme and settings.scale. Until the first snapshot the page is
   drawn in Hearth at 100%, which is where the DLL starts too. */

(function (UI) {
  "use strict";

  var BASE_PX = 16;
  var BASE_HEIGHT = 1080;
  var SCREEN_MIN = 0.75;
  var SCREEN_MAX = 3;
  var SCALE_MIN = 0.7;
  var SCALE_MAX = 1.6;

  var THEMES = ["hearth", "ember", "dusk", "frost", "grove", "vellum"];

  // A row's height, in rem: the record's 3.5, and 1.1 for its last change
  // underneath (.row-last).
  var ROW_REM = 4.6;

  var userScale = 1;
  var theme = "hearth";
  var listeners = [];
  var applied = "";

  function screen() {
    var h = window.innerHeight || BASE_HEIGHT;
    return Math.max(SCREEN_MIN, Math.min(SCREEN_MAX, h / BASE_HEIGHT));
  }

  function clampScale(s) { return Math.max(SCALE_MIN, Math.min(SCALE_MAX, s)); }

  // The root font size in px: one rem.
  function rootPx() { return BASE_PX * screen() * userScale; }

  // A length in rem, in px. (Named for the text size it once multiplied by.)
  function textPx(rem) { return rem * rootPx(); }

  // Sets the root font size and --row-h, and tells whoever listens when
  // either moved. A resize moves the screen's part; a snapshot or the
  // player's Size the rest.
  function draw() {
    var root = document.documentElement;
    var px = rootPx();
    var row = Math.round(ROW_REM * px);
    var key = px.toFixed(3) + "|" + row;
    if (key === applied) return false;
    applied = key;
    root.style.fontSize = px.toFixed(3) + "px";
    root.style.setProperty("--row-h", row + "px");
    listeners.forEach(function (fn) { fn(); });
    return true;
  }

  function setTheme(name) {
    var t = String(name || "").toLowerCase();
    if (THEMES.indexOf(t) < 0) t = "hearth";
    theme = t;
    document.documentElement.setAttribute("data-theme", t);
  }

  // The player's Size, as a factor (1 is 100%). Returns whether the page was
  // drawn again.
  function setScale(s) {
    if (typeof s === "number" && isFinite(s)) userScale = clampScale(s);
    return draw();
  }

  // Takes the look from a snapshot. A scale that is not a number leaves the
  // Size as it was.
  function apply(snapshot) {
    var s = snapshot && snapshot.settings;
    if (s && s.theme) setTheme(s.theme);
    return setScale(s ? s.scale : undefined);
  }

  window.addEventListener("resize", function () { draw(); });

  UI.display = {
    THEMES: THEMES,
    apply: apply,
    draw: draw,
    rootPx: rootPx,
    textPx: textPx,
    setTheme: setTheme,
    setScale: setScale,
    theme: function () { return theme; },
    scale: function () { return userScale; },
    onChange: function (fn) { listeners.push(fn); }
  };
  setTheme(theme);
  draw();
})(window.SNRomUI = window.SNRomUI || {});
