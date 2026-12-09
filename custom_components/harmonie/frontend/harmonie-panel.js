// Panneau Harmonie pour Home Assistant (composant web sans dépendance).
// Tout le texte saisi passe par textContent / value : jamais d'innerHTML.
const ICONS = {
  speaker: "M7 3h10v18H7zM12 8a1 1 0 100-2 1 1 0 000 2zM12 18a3 3 0 100-6 3 3 0 000 6z",
  plug: "M9 2v5M15 2v5M6 7h12v4a6 6 0 01-12 0zM12 17v5",
  fan: "M12 12m-1 0a1 1 0 102 0 1 1 0 10-2 0M12 11c0-4 1-8 4-8s2 5-4 8zM13 12c4 0 8 1 8 4s-5 2-8-4zM12 13c0 4-1 8-4 8s-2-5 4-8zM11 12c-4 0-8-1-8-4s5-2 8 4z",
  blinds: "M4 3h16M5 7h14M5 11h14M5 15h14M12 15v6",
  projector: "M3 8h18v8H3zM15 12a2 2 0 104 0 2 2 0 00-4 0M6 16v2M18 16v2",
  thermo: "M10 14V5a2 2 0 014 0v9a4 4 0 11-4 0z",
  tv: "M3 5h18v12H3zM8 21h8M12 17v4",
  pc: "M4 4h16v11H4zM2 19h20M9 15v4M15 15v4",
  pad: "M3 8h18v9H3zM8 11v3M6.5 12.5h3",
  music: "M9 18V6l10-2v12M6.5 20a2.5 2.5 0 100-5 2.5 2.5 0 000 5zM16.5 18a2.5 2.5 0 100-5 2.5 2.5 0 000 5z",
  film: "M3 4h18v16H3zM7 4v16M17 4v16",
  lamp: "M9 18h6M10 21h4M12 3a6 6 0 00-4 10.5c.7.7 1 1.5 1 2.5h6c0-1 .3-1.8 1-2.5A6 6 0 0012 3z",
};
// Icônes officielles des activités (113, extraites de l'application Logitech) : le champ Icon d'une activité est le GUID de l'icône.
const ICONS_BASE = "https://raw.githubusercontent.com/oliv2776/Harmonie/main/apps/full/Resources/icones/";
// Réglages de la télécommande (champs « Settings » de la configuration)
function devKind(d) {
  if (d.icon && ICONS[d.icon]) return d.icon;
  if (d.type === "ha") return ({ switch: "plug", fan: "fan", cover: "blinds", climate: "thermo" })[(d.ha_entity || "").split(".")[0]] || "lamp";
  return ({ 1: "tv", 2: "film", 3: "music", 4: "film" })[d.type] || "pad";
}
const DEV_ICONS = [["tv", "Télévision"], ["pc", "Ordinateur"], ["film", "Lecteur"], ["pad", "Boîtier"], ["music", "Audio"], ["speaker", "Enceinte"], ["projector", "Projecteur"],
  ["lamp", "Lumière"], ["plug", "Prise"], ["fan", "Ventilateur"], ["blinds", "Volet"], ["thermo", "Chauffage"]];
const BOOLS = { TwelveHourClock: "Horloge 12 heures", IsWiFiEnabled: "Wi-Fi", ScreenLockFlag: "Verrouillage de l'écran",
  EditLock: "Verrouillage de l'édition", HapticFlag: "Retour haptique", AccelFlag: "Capteur de mouvement",
  TimeZoneFlag: "Fuseau horaire automatique" };
const NUMS = { ScreenBrightness: "Luminosité de l'écran", KeyBrightness: "Luminosité des touches",
  ScreenTimeout: "Délai d'extinction de l'écran", HapticEffect: "Effet haptique",
  ActivityPressDuration: "Durée d'appui pour lancer une activité" };
// touches physiques réglables par activité (noms Harmony → libellés)
const TOUCHES = [["Select", "OK"], ["Menu", "Menu"], ["Home", "Accueil"], ["Exit", "Sortie"], ["Info", "Info"], ["Guide", "Guide"],
  ["DirectionUp", "Haut"], ["DirectionDown", "Bas"], ["DirectionLeft", "Gauche"], ["DirectionRight", "Droite"],
  ["VolumeUp", "Volume +"], ["VolumeDown", "Volume −"], ["VolumeMute", "Muet"], ["ChannelUp", "Chaîne +"], ["ChannelDown", "Chaîne −"],
  ["PrevChannel", "Chaîne précédente"], ["Play", "Lecture"], ["Pause", "Pause"], ["Stop", "Stop"], ["Rewind", "Retour rapide"],
  ["FastForward", "Avance rapide"], ["Record", "Enregistrer"], ["DVR", "DVR"], ["Favorites", "Favoris"],
  ["Red", "Rouge"], ["Green", "Vert"], ["Yellow", "Jaune"], ["Blue", "Bleu"],
  ["SwipeUp", "Geste ↑ (écran)"], ["SwipeDown", "Geste ↓ (écran)"], ["SwipeLeft", "Geste ← (écran)"],
  ["SwipeRight", "Geste → (écran)"], ["Tap", "Toucher (écran)"]];
const GESTES = [["short", "Appui bref"], ["long", "Appui long"], ["double", "Double clic"], ["triple", "Triple clic"]];
const uid = () => Math.random().toString(36).slice(2, 10);
// Signal porté par une commande (champ « ir ») : « irp:NEC1:4:-1:8 » ou code Pronto.
function irLabel(ir) {
  const m = /^irp:([^:]+):(-?\d+):(-?\d+):(-?\d+)$/.exec(ir || "");
  if (m) return m[1] + " " + m[2] + (m[3] !== "-1" ? "." + m[3] : "") + " / " + m[4];
  return ir ? "code brut" : "sans code";
}
// Alimentation devinée d'après les noms des commandes (PowerOn/PowerOff, sinon une bascule).
function devinerAlim(cmds) {
  const n = cmds.map(c => c.name), f = re => n.find(x => re.test(x.replace(/[\s_-]/g, "")));
  const on = f(/^(power)?on$/i), off = f(/^(power)?off$/i), tg = f(/^power(toggle)?$/i);
  if (on && off) return { type: "discrete", on: [on], off: [off], toggle: [] };
  if (tg) return { type: "toggle", on: [], off: [], toggle: [tg] };
  return { type: "", on: [], off: [], toggle: [] };
}

function h(tag, attrs = {}, ...kids) {
  const e = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (k === "class") e.className = v;
    else if (k.startsWith("on")) e.addEventListener(k.slice(2), v);
    else if (v !== false && v != null) e.setAttribute(k, v === true ? "" : v);
  }
  for (const c of kids.flat()) if (c != null) e.append(c.nodeType ? c : document.createTextNode(c));
  return e;
}
function icon(name, size = 26) {
  const s = document.createElementNS("http://www.w3.org/2000/svg", "svg");
  s.setAttribute("viewBox", "0 0 24 24"); s.setAttribute("width", size); s.setAttribute("height", size);
  s.setAttribute("fill", "none"); s.setAttribute("stroke", "currentColor");
  s.setAttribute("stroke-width", "1.6"); s.setAttribute("stroke-linecap", "round"); s.setAttribute("aria-hidden", "true");
  const p = document.createElementNS("http://www.w3.org/2000/svg", "path");
  p.setAttribute("d", ICONS[name] || ICONS.tv); s.append(p); return s;
}
function migrate(c) {
  c.settings = c.settings || {}; c.wallpaper = c.wallpaper || null;
  c.wallpapers = (c.wallpapers || []).filter(w => w && w.image).slice(0, MAX_WP);
  if (c.wallpaper && c.wallpaper.image && !c.wallpapers.some(w => w.image === c.wallpaper.image)) c.wallpapers.unshift(c.wallpaper), c.wallpapers.length = Math.min(c.wallpapers.length, MAX_WP);
  c.devices.forEach(d => { d.commands = (d.commands || []).map(x => typeof x === "string" ? { name: x, keycode: "" } : x); d.inputs = d.inputs || []; d.power = d.power || {}; });
  c.activities.forEach(a => {
    if (!a.steps) a.steps = (a.devices || []).map(id => ({ device: id, command: "Power" }));
    if (!a.type) a.type = 5;
    a.favorites = Array.isArray(a.favorites) ? a.favorites : [];
    delete a.devices;
  });
  return c;
}

class HarmoniePanel extends HTMLElement {
  constructor() {
    super();
    this._tab = "activites"; this._sel = null; this._cfg = null; this._adding = false; this._err = ""; this._wmsg = "";
    this.attachShadow({ mode: "open" });
  }
  set hass(h_) {
    const first = !this._hass; this._hass = h_;
    if (first) this._load(); else this._majVoyant();   // le voyant suit le hub sans tout redessiner
  }
  // Entité du hub ESPHome par la fin de son identifiant (comme activites.py) : nom par défaut.
  _entiteHub(domaine, suffixe) {
    const st = (this._hass && this._hass.states) || {};
    return Object.keys(st).find(k => k.startsWith(domaine + ".") && k.endsWith(suffixe)) || null;
  }
  // Voyant de la télécommande : capteur « État de la télécommande » du hub.
  _etatVoyant() {
    const id = this._entiteHub("sensor", "_etat_de_la_telecommande");
    if (!id) return ["gris", "Voyant indisponible", "Capteur « État de la télécommande » introuvable : reflasher le hub avec la dernière version."];
    const v = this._hass.states[id].state;
    if (v === "détectée") return ["vert", "Télécommande détectée", "Entendue par le hub il y a moins de 5 minutes."];
    if (v === "absente") return ["orange", "Télécommande absente", "Pas entendue depuis plus de 5 minutes (ou pas encore depuis le démarrage du hub). Elle peut simplement être en veille : appuyez sur une touche."];
    if (v === "perdue") return ["rouge", "Télécommande perdue", "Pas entendue depuis plus d'une heure. Essayez « Mode appairage »."];
    return ["gris", "Hub injoignable", "Le hub ne répond pas à Home Assistant (" + v + ")."];
  }
  _voyant() {
    const [c, t, d] = this._etatVoyant();
    this._voyantEl = h("span", { class: "voyant " + c, role: "status", title: d }, h("span", { class: "pt", "aria-hidden": "true" }), t);
    this._voyantCle = c + t;
    return this._voyantEl;
  }
  _majVoyant() {
    if (!this._voyantEl || !this._voyantEl.isConnected) return;
    const [c, t, d] = this._etatVoyant();
    if (c + t === this._voyantCle) return;
    this._voyantCle = c + t;
    this._voyantEl.className = "voyant " + c; this._voyantEl.title = d;
    this._voyantEl.replaceChildren(h("span", { class: "pt", "aria-hidden": "true" }), t);
  }
  async _modeAppairage() {
    const id = this._entiteHub("button", "_mode_appairage");
    this._err = ""; this._syncMsg = "";
    if (!id) { this._err = "Bouton « Mode appairage » introuvable : reflasher le hub avec la dernière version."; this._render(); return; }
    try {
      await this._hass.callService("button", "press", { entity_id: id });
      this._syncMsg = "Appairage ouvert 60 s : lancez maintenant l'appairage sur la télécommande.";
    } catch (e) { this._err = "Mode appairage impossible : " + (e.message || e.code || e); }
    this._render();
  }
  set narrow(v) { this._narrow = v; }
  async _load() {
    try {
      this._cfg = await this._hass.callWS({ type: "harmonie/get_config" });
    } catch (e) {
      this._local = true;
      try { this._cfg = JSON.parse(localStorage.getItem("harmonie-apercu")); } catch (_) {}
      this._cfg = this._cfg || { devices: [], activities: [], pending: false };
    }
    migrate(this._cfg); this._snap = JSON.stringify(this._cfg); this._render(); this._loadIcons();
    // séquences et touches d'écran du lot, applis de l'Apple TV (lecture seule)
    if (!this._local) this._hass.callWS({ type: "harmonie/infos_lot" }).then(r => { this._lotInfo = r; this._render(); }).catch(() => {});
  }
  async _save(noHist) {
    const now = JSON.stringify(this._cfg);
    if (noHist !== true && this._snap && this._snap !== now) { this._undo = this._undo || []; this._undo.push(this._snap); if (this._undo.length > 30) this._undo.shift(); this._redo = []; }
    if (this._local) {
      this._cfg.pending = true;
      try { localStorage.setItem("harmonie-apercu", JSON.stringify(this._cfg)); } catch (_) { this._err = "Stockage local plein : l'image est peut-être trop lourde."; }
    } else {
      try { this._cfg = migrate(await this._hass.callWS({ type: "harmonie/save_config", config: this._cfg })); this._err = ""; }
      catch (e) { this._err = "Enregistrement impossible : " + (e.message || e); }
    }
    this._snap = JSON.stringify(this._cfg); this._render();
  }
  _jauge() {
    const o = this._cfg && this._cfg.hub;
    if (!o) return null;
    const pc = Math.min(100, Math.round(o.ressources / o.max * 100));
    const niveau = pc >= 90 ? "plein" : pc >= 70 ? "haut" : "";
    return h("div", { class: "jauge " + niveau, role: "meter", "aria-valuemin": "0", "aria-valuemax": String(o.max), "aria-valuenow": String(o.ressources),
      "aria-label": "Place dans le hub",
      title: `Le hub garde au plus ${o.max} ressources (réglages, listes, images). Un logo de touche en prend 2, un favori 1. `
        + `Taille totale : ${Math.round(o.octets / 1024)} Ko. La télécommande ne donne pas sa mémoire libre, mais elle a de la marge.` },
      h("span", { class: "jauge-t" }, `Hub : ${o.ressources} / ${o.max}`),
      h("span", { class: "jauge-b" }, h("span", { style: `width:${pc}%` })));
  }
  _history(dir) {
    this._undo = this._undo || []; this._redo = this._redo || [];
    const from = dir < 0 ? this._undo : this._redo, to = dir < 0 ? this._redo : this._undo;
    if (!from.length) return;
    to.push(this._snap); this._cfg = migrate(JSON.parse(from.pop()));
    this._wiz = null; this._adding = false; this._editDev = null; this._sel = null; this._save(true);
  }
  async _synchroniser() {
    this._syncing = true; this._err = ""; this._syncMsg = ""; this._render();
    try {
      const r = await this._hass.callWS({ type: "harmonie/synchroniser" });
      this._cfg = migrate({ images_perso: this._cfg.images_perso, logos: this._cfg.logos, hub: this._cfg.hub, ...r.config }); this._snap = JSON.stringify(this._cfg);
      this._syncMsg = r.ressources + " ressources chargées dans le hub. Lance « Synchroniser » pour les enregistrer dans la télécommande.";
    } catch (e) { this._err = "Chargement impossible : " + (e.message || e.code || e); }
    this._syncing = false; this._render();
  }
  async _apercuSynchro() {
    this._err = "";
    try { this._preview = await this._hass.callWS({ type: "harmonie/apercu_synchro" }); }
    catch (e) { this._preview = null; this._err = "Aperçu impossible : " + (e.message || e.code || e); }
    this._render();
  }
  _previewDialog() {
    const P = this._preview, close = () => { this._preview = null; this._render(); };
    const ch = P.changements || [], res = P.ressources || [];
    const quand = P.derniere ? "depuis la synchro du " + new Date(P.derniere).toLocaleString("fr-FR") : "depuis le lot importé";
    return this._modal("Avant de charger dans le hub", close, h("div", { class: "mbody mb" },
      h("p", { class: "mut" }, "Changements " + quand + " :"),
      ch.length ? h("ul", {}, ...ch.map(t => h("li", {}, t))) : h("p", {}, "Aucun changement de configuration."),
      h("p", { class: "mut" }, res.length ? "La télécommande téléchargera : " + res.map(r => r.nom + " (" + r.etat + ")").join(", ") + "."
        : "Aucune ressource ne change : la télécommande n'aura rien à télécharger.")),
      h("div", { class: "wnav" }, h("span", { class: "grow" }), h("button", { class: "danger", onclick: close }, "Annuler"),
        h("button", { class: "pri", onclick: () => { this._preview = null; this._synchroniser(); } }, "Charger dans le hub")));
  }
  async _essayerIr(ir) {
    try { await this._hass.callWS({ type: "harmonie/ir_essayer", ir }); this._syncMsg = "Code émis par le hub."; }
    catch (e) { this._err = "Émission impossible : " + (e.message || e.code || e); }
    this._render();
  }
  async _synchroTelecommande() {
    this._remoteSync = true; this._err = ""; this._syncMsg = ""; this._render();
    try {
      await this._hass.callWS({ type: "harmonie/synchro_telecommande" });
      this._syncMsg = "Synchro demandée : la télécommande l'affiche à son prochain échange (hors socle, réveillée).";
    } catch (e) { this._err = "Synchronisation impossible : " + (e.message || e.code || e); }
    this._remoteSync = false; this._render();
  }
  _render() {
    const root = this.shadowRoot; root.replaceChildren();
    root.append(h("style", {}, CSS));
    if (!this._cfg) { root.append(h("p", { class: "mut" }, this._err || "Chargement…")); return; }
    // onglets : ordre choisi par glisser-déposer, gardé dans ce navigateur
    const NOMS = { activites: "Activités", appareils: "Appareils", reglages: "Réglages", favoris: "Favoris", fond: "Fond d'écran", lot: "Lot" };
    let ordre = [];
    try { ordre = JSON.parse(localStorage.getItem("harmonie-onglets") || "[]"); } catch (_) { ordre = []; }
    ordre = (Array.isArray(ordre) ? ordre : []).filter(k => k in NOMS);
    for (const k of Object.keys(NOMS)) if (!ordre.includes(k)) ordre.push(k);
    if (!(this._tab in NOMS)) this._tab = ordre[0];
    const tabs = h("nav", { class: "tabs", "aria-label": "Onglets (glisser pour réordonner)" }, ...ordre.map(k => {
      const b = h("button", { class: this._tab === k ? "on" : "", draggable: "true", title: "Glisser pour changer l'ordre",
        onclick: () => { this._tab = k; this._render(); } }, NOMS[k]);
      b.addEventListener("dragstart", e => { this._ongletTire = k; e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", k); b.classList.add("tire"); });
      b.addEventListener("dragend", () => { this._ongletTire = null; b.classList.remove("tire"); });
      b.addEventListener("dragover", e => { if (this._ongletTire && this._ongletTire !== k) { e.preventDefault(); b.classList.add("cible"); } });
      b.addEventListener("dragleave", () => b.classList.remove("cible"));
      b.addEventListener("drop", e => {
        e.preventDefault(); const src = this._ongletTire; this._ongletTire = null;
        if (!src || src === k) return;
        const versDroite = ordre.indexOf(src) < ordre.indexOf(k);
        const o = ordre.filter(x => x !== src); o.splice(o.indexOf(k) + (versDroite ? 1 : 0), 0, src);
        try { localStorage.setItem("harmonie-onglets", JSON.stringify(o)); } catch (_) { /* stockage indisponible */ }
        this._render();
      });
      return b;
    }));
    const head = h("header", {}, h("h1", {}, "Harmonie", this._local ? h("small", {}, "  · aperçu, données locales à ce navigateur") : null),
      h("div", { class: "right" },
        h("button", { class: "sec", disabled: !(this._undo || []).length, title: "Défaire la dernière modification", onclick: () => this._history(-1) }, "↶ Défaire"),
        h("button", { class: "sec", disabled: !(this._redo || []).length, title: "Refaire", onclick: () => this._history(1) }, "↷ Refaire"),
        this._cfg.pending ? h("span", { class: "warn" }, "Modifications non envoyées à la télécommande") : null,
        this._syncMsg ? h("span", { class: "mut", role: "status" }, this._syncMsg) : null,
        this._local ? null : this._voyant(),
        this._jauge(),
        h("button", { class: "sec", disabled: this._local,
          title: "Ouvre l'appairage du hub pendant 60 s ; lancez ensuite l'appairage sur la télécommande. Sans appairage, la liaison actuelle est gardée.",
          onclick: () => this._modeAppairage() }, "Mode appairage"),
        h("button", { class: "sec", disabled: this._local || this._syncing,
          title: "Génère la configuration et la charge dans le hub (la télécommande n'est pas modifiée)",
          onclick: () => this._apercuSynchro() }, this._syncing ? "Chargement…" : "Charger dans le hub"),
        h("button", { class: "pri", disabled: this._local || this._syncing || this._remoteSync,
          title: "La télécommande se synchronise : elle récupère ce que le hub sert et l'enregistre",
          onclick: () => this._synchroTelecommande() }, this._remoteSync ? "Demande…" : "Synchroniser")));
    root.append(head, tabs);
    if (this._err) root.append(h("p", { class: "err", role: "alert" }, this._err));
    if (this._preview) root.append(this._previewDialog());
    root.append({ activites: () => this._activities(), favoris: () => this._favTab(), appareils: () => this._devices(), boutons: () => this._buttons(),
      reglages: () => this._settings(), fond: () => this._wallpaper(), lot: () => this._lot() }[this._tab]());
  }

  // ----- Activités : nom, type (donc icône), séquence d'étapes appareil + commande
  _activities() {
    const c = this._cfg, sel = c.activities.find(a => a.id === this._sel);
    // Colonne des activités : l'ordre est celui de la télécommande. On glisse une ligne par sa
    // poignée ; la ligne se place au-dessus ou au-dessous de celle survolée.
    const row = (a, n) => {
      const r = h("li", { class: "arow" + (a === sel ? " sel" : ""), draggable: "true",
        onclick: () => { this._sel = a.id; this._render(); } },
        h("span", { class: "grip", title: "Glisser pour réordonner", "aria-hidden": "true" }, "⠿"),
        h("span", { class: "num" }, String(n + 1)),
        h("span", { class: "aico" }, this._actIcon(a, 30)),
        h("span", { class: "anm" }, h("b", {}, a.name || "(sans nom)"),
          h("small", {}, a.steps.length ? a.steps.length + " étape(s)" : "")));
      r.addEventListener("dragstart", e => { this._drag = a; r.classList.add("drag"); e.dataTransfer.effectAllowed = "move"; e.dataTransfer.setData("text/plain", a.id); });
      r.addEventListener("dragend", () => { this._drag = null; r.classList.remove("drag"); });
      r.addEventListener("dragover", e => {
        if (!this._drag || this._drag === a) return;
        e.preventDefault();
        const b = r.getBoundingClientRect(), bas = e.clientY > b.top + b.height / 2;
        r.classList.toggle("over-haut", !bas); r.classList.toggle("over-bas", bas);
      });
      r.addEventListener("dragleave", () => r.classList.remove("over-haut", "over-bas"));
      r.addEventListener("drop", e => {
        e.preventDefault(); r.classList.remove("over-haut", "over-bas");
        const l = this._cfg.activities, d = this._drag; this._drag = null;
        if (!d || d === a) return;
        const b = r.getBoundingClientRect();
        l.splice(l.indexOf(d), 1); l.splice(l.indexOf(a) + (e.clientY > b.top + b.height / 2 ? 1 : 0), 0, d);
        this._save();
      });
      return r;
    };
    const grid = h("div", { class: "acol" },
      h("h3", {}, "Activités"),
      h("p", { class: "mut" }, "Glisse ⠿ pour changer l'ordre sur la télécommande."),
      h("ol", { class: "alist" }, ...c.activities.map(row)),
      h("button", { class: "aadd", onclick: () => this._newActivity() }, "＋ Ajouter une activité"));
    return h("div", { class: "split asplit" }, grid, sel ? this._actEditor(sel) : h("p", { class: "mut" }, "Choisis une activité."), this._wiz ? this._wizard() : null);
  }
  async _loadIcons() {
    if (this._icons || this._iconsBusy) return;
    this._iconsBusy = true;
    try { this._icons = await (await fetch(ICONS_BASE + "index.json")).json(); } catch (e) { this._icons = []; }
    this._iconsBusy = false; this._render();
  }
  _actIcon(a, size) {
    if (a.image && a.image.png) return h("img", { src: "data:image/png;base64," + a.image.png, width: size, height: size, alt: "", class: "oi dark" });
    const ic = (this._icons || []).find(i => i.guid.toLowerCase() === (a.icon || "").toLowerCase());
    const img = ic ? h("img", { src: ICONS_BASE + ic.fichier, width: size, height: size, alt: "", class: "oi" }) : icon("lamp", 26);
    // image perso faite avec l'app sur le Mac : visible sur la télécommande seulement
    const perso = a.origin_id != null && ((this._cfg && this._cfg.images_perso) || []).includes(a.origin_id);
    return perso ? h("span", { class: "pimg", title: "Image personnalisée sur la télécommande (non affichable ici). Choisir une icône la remplace." }, img, h("span", { class: "pb" }, "perso")) : img;
  }
  _iconGrid(current, onpick) {
    if (!this._icons) return h("p", { class: "mut" }, "Chargement des icônes…");
    if (!this._icons.length) return h("p", { class: "err" }, "Icônes injoignables (internet requis).");
    return h("div", { class: "igrid" }, ...this._icons.map(i => h("button", { class: "ib" + (current && current.toLowerCase() === i.guid.toLowerCase() ? " on" : ""), "aria-label": "Icône " + i.fichier, onclick: () => onpick(i.guid) },
      h("img", { src: ICONS_BASE + i.fichier, width: 44, height: 44, alt: "", loading: "lazy" }))));
  }
  _lightCtl(d, cmd, holder, onchg) {
    if (!d || d.type !== "ha" || !(d.ha_entity || "").startsWith("light.") || cmd !== "Allumer") return null;
    const D = () => holder.data || (holder.data = {}), cur = holder.data || {};
    // sans luminosité, light.turn_on garde la dernière luminosité de la lampe
    const garder = !cur.brightness;
    const val = h("b", {}, garder ? "précédente" : cur.brightness + " %");
    const bri = h("input", { type: "range", min: 1, max: 100, value: cur.brightness || 100, disabled: garder, "aria-label": "Luminosité de " + d.name });
    bri.addEventListener("input", () => { val.textContent = bri.value + " %"; });
    bri.addEventListener("change", () => { D().brightness = +bri.value; onchg(); });
    const keep = h("input", { type: "checkbox", checked: garder, "aria-label": "Garder la luminosité précédente" });
    keep.addEventListener("change", () => { if (keep.checked) delete D().brightness; else D().brightness = +bri.value || 100; onchg(); });
    const SW = [["Blanc chaud", { kelvin: 2700 }, "#ffb35c"], ["Blanc neutre", { kelvin: 4000 }, "#ffd9a8"], ["Blanc froid", { kelvin: 6500 }, "#d6e4ff"],
      ["Rouge", { rgb: [255, 0, 0] }, "#ff0000"], ["Orange", { rgb: [255, 128, 0] }, "#ff8000"], ["Jaune", { rgb: [255, 220, 0] }, "#ffdc00"], ["Vert", { rgb: [0, 200, 0] }, "#00c800"],
      ["Cyan", { rgb: [0, 200, 255] }, "#00c8ff"], ["Bleu", { rgb: [0, 64, 255] }, "#0040ff"], ["Violet", { rgb: [150, 0, 255] }, "#9600ff"], ["Rose", { rgb: [255, 64, 160] }, "#ff40a0"]];
    const same = v => v.kelvin ? cur.kelvin === v.kelvin : !!cur.rgb && cur.rgb.join() === v.rgb.join();
    const pick = v => { const x = D(); delete x.rgb; delete x.kelvin; Object.assign(x, v); onchg(); };
    const none = !cur.rgb && !cur.kelvin;
    const sw = [h("button", { class: "sw none" + (none ? " on" : ""), title: "Couleur inchangée", "aria-label": "Couleur inchangée", onclick: () => { const x = D(); delete x.rgb; delete x.kelvin; onchg(); } }, "∅"),
      ...SW.map(([n, v, c]) => h("button", { class: "sw" + (same(v) ? " on" : ""), title: n, "aria-label": n, style: "background:" + c, onclick: () => pick(v) }))];
    const other = h("input", { type: "color", class: "sw oth", title: "Autre couleur", "aria-label": "Autre couleur", value: cur.rgb ? "#" + cur.rgb.map(x => x.toString(16).padStart(2, "0")).join("") : "#ffffff" });
    other.addEventListener("change", () => pick({ rgb: [1, 3, 5].map(i => parseInt(other.value.slice(i, i + 2), 16)) }));
    const label = cur.kelvin ? (SW.find(([, v]) => v.kelvin === cur.kelvin) || ["Blanc"])[0] : cur.rgb ? ((SW.find(([, v]) => v.rgb && same(v)) || ["Personnalisée"])[0]) : "inchangée";
    return h("div", { class: "lc" }, h("label", { class: "inl" }, keep, h("span", {}, "Garder la luminosité précédente")), h("label", {}, h("span", {}, "Luminosité ", val), bri),
      h("div", { class: "lcc" }, h("span", { class: "mut" }, "Couleur : " + label), h("div", { class: "sws" }, ...sw, other)));
  }
  _newActivity() {
    this._wiz = { step: 1, name: "", icon: "", devices: [], channel: "", volume: "", inputs: {}, ha: {}, hd: {}, favs: [], dq: "" };
    this._loadIcons();
    this._render();
  }
  // Échap ferme la fenêtre ouverte, même quand le focus a quitté la fenêtre (ex. après un clic sur une liste).
  _installEsc() {
    if (this._escH) return;
    this._escH = e => {
      if (e.key !== "Escape") return;
      if (this._adding) { this._adding = false; this._ar = null; this._haf = null; this._render(); }
      else if (this._wiz) { this._wiz = null; this._render(); }
    };
    document.addEventListener("keydown", this._escH);
  }
  // Chaînes favorites : nom + numéro, présélection des chaînes de la TNT, ajout libre, ordre modifiable.
  _favEditor(favs, onchg) {
    const TNT = [["TF1", "1"], ["France 2", "2"], ["France 3", "3"], ["Canal+", "4"], ["France 5", "5"], ["M6", "6"], ["Arte", "7"], ["C8", "8"], ["W9", "9"], ["TMC", "10"],
      ["TFX", "11"], ["NRJ", "12"], ["LCP", "13"], ["France 4", "14"], ["BFM TV", "15"], ["CNews", "16"], ["CStar", "17"], ["Gulli", "18"], ["L'Équipe", "21"], ["6ter", "22"],
      ["RMC Story", "23"], ["RMC Découverte", "24"], ["Chérie", "25"], ["franceinfo", "27"]];
    const MAXF = 50, has = ch => favs.some(f => f.channel === ch);
    const add = (name, ch) => { name = (name || "").trim(); ch = (ch || "").trim(); if (!name || !/^[0-9A-Za-z.\-]{1,8}$/.test(ch) || favs.length >= MAXF) return false; favs.push({ id: uid(), name: name.slice(0, 40), channel: ch }); onchg(); return true; };
    const list = h("ol", { class: "favs" }, ...favs.map((f, i) => {
      const nm = h("input", { value: f.name, maxlength: 40, "aria-label": "Nom de la chaîne" }), ch = h("input", { value: f.channel, maxlength: 8, class: "fnum", "aria-label": "Numéro de " + f.name });
      nm.addEventListener("change", () => { f.name = nm.value.trim() || f.name; onchg(true); });
      ch.addEventListener("change", () => { if (/^[0-9A-Za-z.\-]{1,8}$/.test(ch.value.trim())) f.channel = ch.value.trim(); onchg(); });
      const mv = d => { const j = i + d; if (j < 0 || j >= favs.length) return; [favs[i], favs[j]] = [favs[j], favs[i]]; onchg(); };
      return h("li", {}, h("span", { class: "ord" }, String(i + 1)), nm, ch, h("button", { class: "x", "aria-label": "Monter", onclick: () => mv(-1) }, "↑"),
        h("button", { class: "x", "aria-label": "Descendre", onclick: () => mv(1) }, "↓"), h("button", { class: "x", "aria-label": "Retirer", onclick: () => { favs.splice(i, 1); onchg(); } }, "✕"));
    }));
    const chips = h("div", { class: "chips" }, ...TNT.map(([n, c]) => h("button", { class: "chip" + (has(c) ? " on" : ""), title: n + " : " + c,
      onclick: () => { if (has(c)) { const k = favs.findIndex(f => f.channel === c); favs.splice(k, 1); onchg(); } else add(n, c); } }, n + " " + c)));
    const fn = h("input", { placeholder: "Nom (ex. Arte HD)", maxlength: 40, "aria-label": "Nom de la chaîne à ajouter" }), fc = h("input", { placeholder: "N°", maxlength: 8, class: "fnum", "aria-label": "Numéro de la chaîne à ajouter" });
    const go = () => { if (add(fn.value, fc.value)) { fn.value = ""; fc.value = ""; } };
    fc.addEventListener("keydown", e => { if (e.key === "Enter") go(); });
    return h("div", { class: "favbox" },
      h("small", { class: "mut" }, "Touche une chaîne pour l'ajouter ou la retirer (numérotation TNT standard : elle peut varier selon ton opérateur)."), chips,
      h("div", { class: "inl" }, fn, fc, h("button", { class: "sec", onclick: go }, "Ajouter")),
      favs.length ? list : h("p", { class: "mut" }, "Aucune chaîne favorite."));
  }
  // Fenêtre modale : même cadre que l'ajout d'appareil.
  _wizard() {
    const w = this._wiz, N = 6, dev = id => this._cfg.devices.find(d => d.id === id);
    const titles = ["Nom et icône", "Appareils utilisés", "Réglages des appareils", "Chaînes favorites", "Test", "Récapitulatif"];
    const close = () => { this._wiz = null; this._render(); };
    let nextBtn;
    const ok = () => (w.step === 1 ? !!w.name.trim() : w.step === 2 ? w.devices.length > 0 : true);
    nextBtn = h("button", { class: "pri", disabled: !ok(), onclick: () => { if (w.step === N) this._finishWizard(); else { w.step++; this._render(); } } }, w.step === N ? "Terminer" : w.step === 5 ? "Passer" : "Suivant");
    const back = h("button", { class: "danger", onclick: () => { if (w.step === 1) close(); else { w.step--; this._render(); } } }, w.step === 1 ? "Annuler" : "Retour");
    let body;
    if (w.step === 1) {
      const i = h("input", { value: w.name, "aria-label": "Nom de l'activité", maxlength: 80, placeholder: "Ex. Regarder la télé" });
      i.addEventListener("input", () => { w.name = i.value; nextBtn.disabled = !ok(); });
      i.addEventListener("keydown", e => { if (e.key === "Enter" && ok()) { w.step++; this._render(); } });
      body = h("div", { class: "mb" }, h("label", {}, "Nom de l'activité", i), h("small", { class: "ct" }, "Icône affichée sur la télécommande (facultatif)"), this._iconGrid(w.icon, g => { w.icon = g; this._render(); }));
      if (!w.name) setTimeout(() => i.focus(), 0);
    } else if (w.step === 2) {
      // Liste groupée par type de matériel ; l'ordre de sélection est l'ordre d'allumage.
      const box = h("div", { class: "pl devpl" }), cnt = h("small", { class: "mut" });
      const q = h("input", { value: w.dq, placeholder: "Chercher un appareil", "aria-label": "Chercher un appareil" });
      const norm = t => String(t || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase();
      const fill = () => {
        const rows = this._cfg.devices.filter(d => norm(d.name + " " + d.maker + " " + d.model).includes(norm(w.dq.trim())));
        const groups = new Map();
        rows.forEach(d => { const g = DEVTYPES[d.type] || (d.type === "ha" ? "Home Assistant" : "Autre"); if (!groups.has(g)) groups.set(g, []); groups.get(g).push(d); });
        const parts = [];
        [...groups.keys()].sort((a, b) => a.localeCompare(b, "fr")).forEach(g => {
          parts.push(h("h4", {}, g));
          groups.get(g).forEach(d => {
            const k = w.devices.indexOf(d.id);
            parts.push(h("button", { class: "pi" + (k >= 0 ? " sel" : ""), onclick: () => { w.devices = k >= 0 ? w.devices.filter(x => x !== d.id) : [...w.devices, d.id]; fill(); nextBtn.disabled = !ok(); } },
              h("span", {}, d.name), h("small", {}, k >= 0 ? "n° " + (k + 1) : "")));
          });
        });
        box.replaceChildren(...(parts.length ? parts : [h("p", { class: "mut pad" }, this._cfg.devices.length ? "Aucun appareil ne correspond." : "Aucun appareil.")]));
        cnt.textContent = w.devices.length + " appareil(s) sélectionné(s) : ils s'allument dans l'ordre choisi";
      };
      q.addEventListener("input", () => { w.dq = q.value; fill(); });
      fill();
      body = this._cfg.devices.length ? h("div", { class: "mb" }, q, box, cnt)
        : h("div", { class: "mb" }, h("p", { class: "mut" }, "Aucun appareil. Ajoutes-en d'abord dans l'onglet Appareils."),
          h("button", { class: "pri", onclick: () => { this._wiz = null; this._tab = "appareils"; this._adding = true; this._render(); } }, "Ajouter un appareil"));
    } else if (w.step === 3) {
      const ir = w.devices.filter(id => dev(id).type !== "ha"), ha = w.devices.filter(id => dev(id).type === "ha");
      const sel = (label, key) => {
        const s = h("select", { "aria-label": label }, h("option", { value: "" }, "Aucun"), ...ir.map(id => h("option", { value: id, selected: w[key] === id }, dev(id).name)));
        s.addEventListener("change", () => { w[key] = s.value; });
        return h("label", {}, label, s);
      };
      const parts = [];
      if (ir.length) {
        parts.push(sel("Quel appareil change les chaînes ?", "channel"), sel("Quel appareil contrôle le volume ?", "volume"));
        const wi = ir.filter(id => dev(id).inputs.length);
        if (wi.length) parts.push(h("h3", {}, "Entrée à utiliser (facultatif)"), ...wi.map(id => { const s = h("select", { "aria-label": "Entrée de " + dev(id).name }, h("option", { value: "" }, "Aucune"), ...dev(id).inputs.map(e => h("option", { value: e.name, selected: w.inputs[id] === e.name }, e.name)));
          s.addEventListener("change", () => { w.inputs[id] = s.value; }); return h("label", {}, dev(id).name, s); }));
      }
      if (ha.length) parts.push(h("h3", {}, "Home Assistant : action au lancement de l'activité"), ...ha.map(id => {
        const d = dev(id), p = d.power || {}, def = (p.type === "discrete" && p.on && p.on[0]) || (p.toggle && p.toggle[0]) || "Power";
        const s = h("select", { "aria-label": "Action pour " + d.name }, ...d.commands.map(c => h("option", { value: c.name, selected: (w.ha[id] || def) === c.name }, c.name)));
        s.addEventListener("change", () => { w.ha[id] = s.value; this._render(); });
        return h("div", {}, h("label", {}, d.name, s), this._lightCtl(d, w.ha[id] || def, w.hd[id] = w.hd[id] || {}, () => this._render())); }));
      body = h("div", { class: "mb" }, ...parts);
    } else if (w.step === 4) {
      body = h("div", { class: "mb" }, w.channel ? null : h("p", { class: "mut" }, "Aucun appareil ne change les chaînes pour cette activité (étape précédente) : les favoris seront enregistrés mais sans effet tant qu'il n'y en a pas. Ils ne partent à la télécommande que si ta configuration importée contient déjà des chaînes favorites (voir Documentation/FAVORIS.md)."),
        this._favEditor(w.favs, () => this._render()));
    } else if (w.step === 5) {
      body = h("div", { class: "mb" }, h("p", {}, "Allume les appareils pour vérifier que tout répond, comme dans l'application officielle."),
        h("button", { class: "pri", disabled: true, title: "Le hub n'est pas encore connecté" }, "Allumer les appareils"),
        h("p", { class: "mut" }, "Test impossible pour l'instant : le hub n'envoie pas encore les ordres infrarouge. Tu peux passer cette étape."));
    } else {
      const n = id => dev(id).name;
      body = h("div", { class: "mb" }, h("h3", {}, w.name), w.icon ? this._actIcon({ icon: w.icon }, 56) : null,
        h("ol", {}, ...w.devices.map(id => h("li", {}, n(id) + (w.inputs[id] ? " · entrée " + w.inputs[id] : "") + (w.ha[id] ? " · " + w.ha[id] : "") + (w.hd[id] && w.hd[id].data && (w.ha[id] || "Allumer") === "Allumer" ? (w.hd[id].data.brightness ? " · " + w.hd[id].data.brightness + " %" : "") + (w.hd[id].data.rgb ? " · couleur" : "") : "") +
          (w.channel === id ? " · chaînes" : "") + (w.volume === id ? " · volume" : "")))),
        w.favs.length ? h("p", {}, "Chaînes favorites : " + w.favs.map(f => f.name + " (" + f.channel + ")").join(", ")) : null,
        h("p", { class: "mut" }, "Les modifications seront envoyées à la télécommande à la prochaine synchronisation."));
    }
    const dots = h("div", { class: "dots", "aria-label": "Étape " + w.step + " sur " + N }, ...titles.map((t, i) => h("span", { class: i + 1 === w.step ? "on" : i + 1 < w.step ? "done" : "", title: t })));
    return this._modal("Nouvelle activité", close, h("div", { class: "mstep" }, h("b", {}, w.step + ". " + titles[w.step - 1]), dots), h("div", { class: "mbody" }, body),
      h("div", { class: "wnav" }, back, h("span", { class: "grow" }), nextBtn));
  }
  _modal(title, onclose, ...parts) {
    this._installEsc();
    const ovl = h("div", { class: "ovl", onclick: e => { if (e.target === ovl) onclose(); } },
      h("div", { class: "dlg dlg-s", role: "dialog", "aria-modal": "true", "aria-label": title },
        h("div", { class: "dhd" }, h("h2", {}, title), h("button", { class: "x", "aria-label": "Fermer", onclick: onclose }, "✕")), ...parts));
    return ovl;
  }
  _finishWizard() {
    const w = this._wiz, steps = [];
    const pw = d => { const p = d.power || {}; return (p.type === "discrete" && p.on && p.on[0]) || (p.toggle && p.toggle[0]) || "Power"; };
    w.devices.forEach(id => { { const st = { device: id, command: w.ha[id] || pw(this._cfg.devices.find(d => d.id === id)) }, hd = w.hd[id] && w.hd[id].data;
      if (hd && Object.keys(hd).length && st.command === "Allumer") st.data = hd; steps.push(st); } if ((w.inputs[id] || "").trim()) steps.push({ device: id, command: "Input " + w.inputs[id].trim() }); });
    const a = { id: uid(), name: w.name.trim(), type: 5, icon: w.icon, steps, roles: { channel: w.channel, volume: w.volume }, favorites: w.favs };
    this._cfg.activities.push(a); this._sel = a.id; this._wiz = null; this._save();
  }
  // Ordre des activités = ordre de la grille ; il devient leur ActivityOrder sur la télécommande.
  _moveAct(a, dx) {
    const l = this._cfg.activities, i = l.indexOf(a), j = i + dx;
    if (i < 0 || j < 0 || j >= l.length) return;
    [l[i], l[j]] = [l[j], l[i]]; this._save();
  }
  _cmdNames(d) {
    // commandes proposées pour un appareil : spéciales (appareil du lot) puis les siennes
    if (!d) return [];
    const info = (this._lotInfo || {}).devices || {}, li = d.origin_id != null ? info[String(d.origin_id)] : null, out = [];
    if (d.type !== "ha" && d.origin_id != null) {
      out.push("Allumer", "Éteindre", ...((li && li.inputs) || []).map(n => "Entrée : " + n));
      if (li && li.apple_tv) out.push(...((this._lotInfo || {}).apple_tv_apps || []).map(n => "App : " + n));
    }
    return out.concat(d.commands.map(c => c.name));
  }
  _screenEditor(a, info) {
    const orig = a.origin_id != null ? ((info.activities[String(a.origin_id)] || {}).ecran || []) : null;
    const devs = this._cfg.devices, nomDev = id => (devs.find(x => x.id === id) || {}).name || "?";
    const note = h("p", { class: "mut" }, "Les touches affichées sur l'écran de la télécommande pendant l'activité. Une modification demande une synchronisation.");
    if (!Array.isArray(a.screen)) {
      const auto = orig ? orig : [];
      return h("div", { class: "bloc" }, note,
        orig ? h("ol", { class: "mut" }, ...(auto.length ? auto.map(b => h("li", {}, b.label + " (" + nomDev(b.device) + " → " + b.command + ")")) : [h("li", {}, "(aucune)")]))
             : h("p", { class: "mut" }, "Générées automatiquement à partir des appareils Home Assistant de la séquence."),
        h("button", { class: "sec", disabled: orig && !this._lotInfo, onclick: () => { a.screen = auto.map(b => ({ label: b.label, device: b.device, command: b.command })); this._save(); } }, "Personnaliser les touches d'écran"));
    }
    const lignes = a.screen.map((b, i) => {
      const lab = h("input", { value: b.label || "", maxlength: 24, placeholder: "Libellé", "aria-label": "Libellé" });
      lab.addEventListener("change", () => { b.label = lab.value.trim(); this._save(); });
      const sel = h("select", { "aria-label": "Appareil" }, ...devs.map(d => h("option", { value: d.id }, d.name)));
      sel.value = b.device;
      sel.addEventListener("change", () => { b.device = sel.value; const d = devs.find(x => x.id === sel.value); b.command = (d && this._cmdNames(d)[0]) || ""; this._save(); });
      const d = devs.find(x => x.id === b.device), lid = "scr-" + i;
      const cmd = h("input", { value: b.command || "", maxlength: 80, list: lid, "aria-label": "Commande" });
      cmd.addEventListener("change", () => { b.command = cmd.value.trim(); if (!b.label) b.label = b.command.replace(/^App : /, ""); this._save(); });
      const mv = dx => { const j = i + dx; if (j < 0 || j >= a.screen.length) return; [a.screen[i], a.screen[j]] = [a.screen[j], a.screen[i]]; this._save(); };
      // icône affichée par la télécommande (FunctionId- : pictogrammes intégrés, puis ceux du lot)
      const icones = (this._lotInfo || {}).icones || [];
      const cle = a.id + ":" + i, ouvert = this._icoOuvert === cle;
      const nomIco = b.logo ? "Logo perso" : b.icon == null ? "Auto" : b.icon === 0 ? "Aucune" : ((icones.find(f => f.id === b.icon) || {}).nom || "n° " + b.icon);
      const ico = h("button", { class: "icob" + (ouvert ? " on" : ""), title: "Icône : " + nomIco, "aria-expanded": ouvert ? "true" : "false",
        onclick: () => { this._icoOuvert = ouvert ? null : cle; this._logoRech = null; this._render(); } },
        b.logo ? h("span", { class: "icof" }, h("img", { src: "data:image/png;base64," + b.logo, alt: "" }))
          : b.icon > 0 && icones.some(f => f.id === b.icon && !f.lot) ? h("span", { class: "icof" }, h("img", { src: ICO_CMD + b.icon + ".png", alt: "" })) : null,
        h("span", {}, nomIco));
      const choisir = v => { delete b.logo; if (v == null) delete b.icon; else b.icon = v; this._icoOuvert = null; this._save(); };
      const poserLogo = img => { b.logo = this._logo(img); delete b.icon; this._icoOuvert = null; this._logoRech = null; this._save(); };
      // logos déjà posés sur des touches d'écran : les réutiliser ne prend aucune place de plus
      const dejaLa = [...new Set(this._cfg.activities.flatMap(x => (x.screen || []).map(e => e.logo).filter(Boolean)))];
      const reprendre = lg => { b.logo = lg; delete b.icon; this._icoOuvert = null; this._logoRech = null; this._save(); };
      const fLogo = h("input", { type: "file", accept: "image/*", style: "display:none", "aria-label": "Image du logo" });
      fLogo.addEventListener("change", async () => {
        const f = fLogo.files && fLogo.files[0]; if (!f) return;
        try {
          const url = URL.createObjectURL(f), img = new Image();
          await new Promise((ok, ko) => { img.onload = ok; img.onerror = ko; img.src = url; });
          URL.revokeObjectURL(url); poserLogo(img);
        } catch (e) { this._err = "Image illisible."; this._render(); }
      });
      const rech = this._logoRech && this._logoRech.cle === cle ? this._logoRech : null;
      const chercher = async nom => {
        this._logoRech = { cle, nom, attente: true, logos: [] }; this._render();
        try {
          const r = await this._hass.callWS({ type: "harmonie/logo_app", nom });
          this._logoRech = { cle, nom, logos: r.logos || [] };
        } catch (e) { this._logoRech = { cle, nom, logos: [], err: e.message || e.code || String(e) }; }
        this._render();
      };
      const champ = h("input", { value: rech ? rech.nom : (b.command || "").replace(/^App : /, "") || b.label || "", maxlength: 60, "aria-label": "Nom de l'appli" });
      champ.addEventListener("keydown", e => { if (e.key === "Enter") chercher(champ.value.trim()); });
      const blocLogo = ouvert ? h("div", { class: "logos" },
        h("span", { class: "mut" }, "Logo perso :"),
        this._cfg.logos ? h("span", { class: this._cfg.logos.utilises > this._cfg.logos.max ? "err" : "mut" },
          `${this._cfg.logos.utilises} / ${this._cfg.logos.max} utilisés` +
          (this._cfg.logos.utilises > this._cfg.logos.max ? " : les derniers ne seront pas envoyés" : `, ${this._cfg.logos.max - this._cfg.logos.utilises} restant(s)`)) : null,
        ...(dejaLa.length ? [h("span", { class: "mut" }, "Déjà utilisés (gratuits) :"),
          ...dejaLa.map(lg => h("button", { class: "icot logo" + (b.logo === lg ? " on" : ""), title: "Réutiliser ce logo (ne prend pas de place)",
            "aria-label": "Réutiliser ce logo", onclick: () => reprendre(lg) }, h("img", { src: "data:image/png;base64," + lg, alt: "" })))] : []),
        h("button", { class: "icot txt", onclick: () => fLogo.click() }, "Image…"), fLogo,
        champ, h("button", { class: "icot txt", onclick: () => chercher(champ.value.trim()) }, "Logo officiel (App Store)"),
        rech && rech.attente ? h("span", { class: "mut" }, "Recherche…") : null,
        rech && rech.err ? h("span", { class: "err" }, rech.err) : null,
        rech && !rech.attente && !rech.err && !rech.logos.length ? h("span", { class: "mut" }, "Aucun résultat.") : null,
        ...(rech ? rech.logos : []).map(l => h("button", { class: "icot logo", title: l.nom, "aria-label": l.nom, onclick: async () => {
          const img = new Image(); await new Promise((ok, ko) => { img.onload = ok; img.onerror = ko; img.src = "data:" + l.type + ";base64," + l.data; }).then(() => poserLogo(img), () => {});
        } }, h("img", { src: "data:" + l.type + ";base64," + l.data, alt: "" }))),
        b.logo ? h("button", { class: "icot txt", onclick: () => choisir(null) }, "Retirer le logo") : null) : null;
      const grille = ouvert ? h("li", { class: "icogrille", role: "listbox", "aria-label": "Choisir l'icône" }, blocLogo,
        h("button", { class: "icot txt" + (b.icon == null && !b.logo ? " on" : ""), title: "Icône de la commande dans le lot", onclick: () => choisir(null) }, "Auto"),
        h("button", { class: "icot txt" + (b.icon === 0 ? " on" : ""), title: "Texte seul", onclick: () => choisir(0) }, "Aucune"),
        ...icones.filter(f => !f.lot).sort((x, y) => x.id - y.id).map(f => h("button", { class: "icot" + (b.icon === f.id ? " on" : ""), title: f.nom, "aria-label": f.nom,
          onclick: () => choisir(f.id) }, h("img", { src: ICO_CMD + f.id + ".png", alt: "" })))) : null;
      return [h("li", { class: "grow r-ecran" }, lab, sel, h("div", {}, cmd, h("datalist", { id: lid }, ...this._cmdNames(d).map(n => h("option", { value: n })))), ico,
        h("div", { class: "btns" }, h("button", { class: "x", "aria-label": "Monter", onclick: () => mv(-1) }, "↑"), h("button", { class: "x", "aria-label": "Descendre", onclick: () => mv(1) }, "↓"),
          h("button", { class: "x", "aria-label": "Retirer", onclick: () => { a.screen.splice(i, 1); this._icoOuvert = null; this._save(); } }, "✕"))), grille];
    });
    const tete = a.screen.length ? h("div", { class: "grow r-ecran mut" }, h("span", {}, "Libellé"), h("span", {}, "Appareil"), h("span", {}, "Commande"), h("span", {}, "Icône"), h("span", {})) : null;
    return h("div", { class: "bloc" }, note, tete, h("ol", { class: "lst" }, ...lignes),
      h("div", { class: "inl" },
        a.screen.length < 30 ? h("button", { class: "sec", onclick: () => { const d = devs[0]; if (!d) return; const c = this._cmdNames(d)[0] || ""; a.screen.push({ label: c, device: d.id, command: c }); this._save(); } }, "Ajouter une touche d'écran") : null,
        h("button", { class: "sec", onclick: () => { delete a.screen; this._save(); } }, "Revenir aux touches d'origine")));
  }
  // Page Favoris de la télécommande : liste commune (cfg.favoris), montrée par les activités choisies
  _favMode(a) {
    const mode = h("select", { "aria-label": "Page Favoris de " + (a.name || "l'activité") },
      h("option", { value: "0" }, "Pas de page Favoris"), h("option", { value: "1" }, "Page Favoris"), h("option", { value: "2" }, "Page Favoris, ouverte au lancement"));
    mode.value = String(a.fav || 0);
    mode.addEventListener("change", () => { const v = parseInt(mode.value, 10); if (v) a.fav = v; else delete a.fav; this._save(); });
    return mode;
  }
  // Onglet Favoris : la page Favoris de la télécommande (cfg.favoris), commune aux activités choisies
  _favTab() {
    const c = this._cfg, devs = c.devices;
    if (!Array.isArray(c.favoris)) c.favoris = [];
    const info = (this._lotInfo || {}).devices || {};
    const atv = devs.find(d => d.origin_id != null && (info[String(d.origin_id)] || {}).apple_tv);
    const aucune = !c.activities.some(a => a.fav);
    const acts = h("div", { class: "bloc" }, h("h3", {}, "1. Activités qui montrent la page Favoris"),
      aucune ? h("p", { class: "warn", role: "alert" }, "Aucune activité ne montre la page Favoris : la télécommande n'en recevra aucun. Choisis au moins une activité avec l'Apple TV.") : null,
      h("ol", { class: "lst" }, ...c.activities.map(a => h("li", { class: "grow r-favact" }, h("span", {}, a.name || "(sans nom)"), this._favMode(a)))),
      h("p", { class: "mut" }, "Seules les activités avec l'Apple TV peuvent l'afficher (les favoris appartiennent à l'Apple TV sur la télécommande)."));
    const logo54 = async (f, nom) => {
      try {
        const r = await this._hass.callWS({ type: "harmonie/logo_app", nom });
        const l = (r.logos || [])[0]; if (!l) return false;
        const img = new Image(); await new Promise((ok, ko) => { img.onload = ok; img.onerror = ko; img.src = "data:" + l.type + ";base64," + l.data; });
        f.logo = this._logo(img, 54); return true;
      } catch (e) { return false; }
    };
    const lignes = c.favoris.map((f, i) => {
      const lab = h("input", { value: f.label || "", maxlength: 24, "aria-label": "Nom" });
      lab.addEventListener("change", () => { f.label = lab.value.trim(); this._save(); });
      const sel = h("select", { "aria-label": "Appareil" }, ...devs.map(d => h("option", { value: d.id }, d.name)));
      sel.value = f.device;
      sel.addEventListener("change", () => { f.device = sel.value; const d = devs.find(x => x.id === sel.value); f.command = (d && this._cmdNames(d)[0]) || ""; this._save(); });
      const d = devs.find(x => x.id === f.device), lid = "fav-" + i;
      const cmd = h("input", { value: f.command || "", maxlength: 80, list: lid, "aria-label": "Action", placeholder: "App : nom de l'appli" });
      cmd.addEventListener("change", () => { f.command = cmd.value.trim(); this._save(); });
      const fimg = h("input", { type: "file", accept: "image/*", style: "display:none", "aria-label": "Image du favori" });
      fimg.addEventListener("change", async () => {
        const file = fimg.files && fimg.files[0]; if (!file) return;
        try {
          const url = URL.createObjectURL(file), img = new Image();
          await new Promise((ok, ko) => { img.onload = ok; img.onerror = ko; img.src = url; });
          URL.revokeObjectURL(url); f.logo = this._logo(img, 54); this._save();
        } catch (e) { this._err = "Image illisible."; this._render(); }
      });
      const vue = h("button", { class: "favlogo", title: "Changer l'image (fichier)", onclick: () => fimg.click() },
        f.logo ? h("img", { src: "data:image/png;base64," + f.logo, alt: "" }) : h("span", {}, "Image…"));
      const store = h("button", { class: "x", title: "Logo officiel (App Store)", "aria-label": "Logo officiel", onclick: async () => {
        store.disabled = true; if (await logo54(f, f.label || (f.command || "").replace(/^App : /, ""))) this._save(); else { this._err = "Aucun logo trouvé pour « " + f.label + " »."; this._render(); } } }, "🔍");
      const mv = dx => { const j = i + dx; if (j < 0 || j >= c.favoris.length) return; [c.favoris[i], c.favoris[j]] = [c.favoris[j], c.favoris[i]]; this._save(); };
      return h("li", { class: "grow r-fav" }, vue, fimg, lab, sel, h("div", {}, cmd, h("datalist", { id: lid }, ...this._cmdNames(d).map(n => h("option", { value: n })))),
        h("div", { class: "btns" }, store, h("button", { class: "x", "aria-label": "Monter", onclick: () => mv(-1) }, "↑"), h("button", { class: "x", "aria-label": "Descendre", onclick: () => mv(1) }, "↓"),
          h("button", { class: "x", "aria-label": "Retirer", onclick: () => { c.favoris.splice(i, 1); this._save(); } }, "✕")));
    });
    const apps = ((this._lotInfo || {}).apple_tv_apps || []).filter(n => !c.favoris.some(f => f.command === "App : " + n));
    const ajApp = h("select", { "aria-label": "Ajouter une appli" }, h("option", { value: "" }, "Ajouter une appli de l'Apple TV…"), ...apps.map(n => h("option", { value: n }, n)));
    ajApp.addEventListener("change", async () => {
      const n = ajApp.value; if (!n || !atv || c.favoris.length >= 16) return;
      ajApp.disabled = true;
      const f = { label: n.slice(0, 24), device: atv.id, command: "App : " + n };
      await logo54(f, n);
      c.favoris.push(f); this._save();
    });
    const tete = c.favoris.length ? h("div", { class: "grow r-fav mut" }, h("span", {}, "Image"), h("span", {}, "Nom affiché"), h("span", {}, "Appareil"), h("span", {}, "Action (appli ou commande)"), h("span", {})) : null;
    const perso = () => {
      const d = atv || devs[0]; if (!d) return;
      c.favoris.push({ label: "Mon favori", device: d.id, command: d === atv ? "App : " : (this._cmdNames(d)[0] || "") });
      this._save();
    };
    return h("section", { class: "card wide favtab" },
      h("h2", {}, "Page Favoris de la télécommande"),
      h("p", { class: "mut" }, "Des tuiles avec une image et un nom. Un appui joue l'action choisie : lancer une appli de l'Apple TV (« App : nom de l'appli »), ou n'importe quelle commande d'un appareil. Clique sur l'image pour mettre la tienne, ou sur 🔍 pour le logo officiel. Ensuite : « Charger dans le hub », puis « Synchroniser »."),
      acts, h("h3", {}, "2. Les favoris"),
      tete, h("ol", { class: "lst" }, ...lignes),
      c.favoris.length < 16 ? h("div", { class: "inl" }, atv ? ajApp : null,
        h("button", { class: "sec", onclick: perso }, "Ajouter un favori perso")) : h("p", { class: "mut" }, "16 favoris au plus."));
  }
  _keysEditor(a) {
    const keys = a.keys = (a.keys && typeof a.keys === "object") ? a.keys : {};
    const nom = k => (TOUCHES.find(t => t[0] === k) || [k, k])[1];
    const action = (k, g) => {
      const cur = keys[k][g], devs = this._cfg.devices;
      const sel = h("select", { "aria-label": nom(k) + " : " + g }, h("option", { value: "" }, "Par défaut"),
        h("option", { value: "__event" }, "Rien (événement seulement)"), ...devs.map(d => h("option", { value: d.id }, d.name)));
      sel.value = !cur ? "" : cur.event ? "__event" : cur.device;
      const d = cur && cur.device ? devs.find(x => x.id === cur.device) : null;
      const lid = "kc-" + k + "-" + g;
      const cmd = d ? h("input", { value: cur.command || "", "aria-label": "Commande", maxlength: 80, list: lid, placeholder: "Commande" }) : null;
      const dl = d ? h("datalist", { id: lid }, ...this._cmdNames(d).map(n => h("option", { value: n }))) : null;
      sel.addEventListener("change", () => {
        if (!sel.value) delete keys[k][g];
        else if (sel.value === "__event") keys[k][g] = { event: true };
        else { const nd = devs.find(x => x.id === sel.value); keys[k][g] = { device: sel.value, command: (nd && nd.commands[0] && nd.commands[0].name) || "" }; }
        this._save();
      });
      if (cmd) cmd.addEventListener("change", () => { keys[k][g].command = cmd.value.trim(); this._save(); });
      return h("div", { class: "grow kg" }, h("span", {}, GESTES.find(x => x[0] === g)[1]), sel, cmd ? h("div", {}, cmd, dl) : h("span", {}));
    };
    const lignes = Object.keys(keys).map(k => {
      const cb = h("input", { type: "checkbox", "aria-label": "Double et triple clic : " + nom(k) });
      cb.checked = !!keys[k].multi;
      cb.addEventListener("change", () => { keys[k].multi = cb.checked; if (!cb.checked) { delete keys[k].double; delete keys[k].triple; } this._save(); });
      return h("li", { class: "kcard" },
        h("div", { class: "khead" }, h("strong", {}, nom(k)),
          h("label", { class: "chk" }, cb, h("span", {}, "Double / triple clic")),
          h("button", { class: "x", "aria-label": "Retirer la touche", onclick: () => { delete keys[k]; this._save(); } }, "✕")),
        ...GESTES.filter(([g]) => keys[k].multi || (g !== "double" && g !== "triple")).map(([g]) => action(k, g)));
    });
    const add = h("select", { "aria-label": "Régler une touche" }, h("option", { value: "" }, "Régler une touche…"),
      ...TOUCHES.filter(t => !keys[t[0]]).map(t => h("option", { value: t[0] }, t[1])));
    add.addEventListener("change", () => { if (add.value) { keys[add.value] = { multi: false }; this._save(); } });
    return h("div", { class: "bloc" },
      h("details", { class: "aide" }, h("summary", {}, "Pas besoin de synchroniser. En savoir plus…"),
        h("p", {}, "« Par défaut » garde le comportement de la télécommande (appui long de l'Apple TV, répétition des flèches et du volume). "
          + "Le double / triple clic retarde l'appui bref de 0,3 s sur cette touche. "
          + "Chaque geste déclenche aussi l'événement harmonie_geste (touche, clics, long) pour vos automatisations.")),
      h("ul", { class: "lst" }, ...lignes), add);
  }
  _actEditor(a) {
    const name = h("input", { value: a.name, "aria-label": "Nom de l'activité", maxlength: 80 });
    name.addEventListener("change", () => { a.name = name.value; this._save(); });
    const chg = h("button", { class: "danger", onclick: () => { this._pickIcon = !this._pickIcon; this._render(); } }, this._pickIcon ? "Fermer les icônes" : "Changer l'icône");
    const info = this._lotInfo || { activities: {}, devices: {}, apple_tv_apps: [] };
    const estLot = d => d && d.type !== "ha" && d.origin_id != null;
    const perso = a.steps.some(st => estLot(this._cfg.devices.find(x => x.id === st.device)));
    const seqLot = a.origin_id != null ? ((info.activities[String(a.origin_id)] || {}).sequence || []) : [];
    const nomDev = id => (this._cfg.devices.find(x => x.id === id) || {}).name || "(appareil inconnu)";
    const steps = h("ol", {}, ...a.steps.map((s, i) => {
      const d = this._cfg.devices.find(x => x.id === s.device);
      const cmd = h("input", { value: s.command, "aria-label": "Commande", maxlength: 80, list: "cmds-" + i });
      cmd.addEventListener("change", () => { s.command = cmd.value; this._save(); });
      const dl = h("datalist", { id: "cmds-" + i }, ...this._cmdNames(d).map(n => h("option", { value: n })));
      const del = h("input", { type: "number", min: 0, max: 30, step: 0.5, value: s.delay ? s.delay / 1000 : "", placeholder: "0", "aria-label": "Attente après l'étape (s)", style: "width:64px" });
      del.addEventListener("change", () => { const v = Math.round(parseFloat(del.value || "0") * 1000); if (v > 0) s.delay = Math.min(v, 30000); else delete s.delay; this._save(); });
      const mv = (dx) => { const j = i + dx; if (j < 0 || j >= a.steps.length) return; [a.steps[i], a.steps[j]] = [a.steps[j], a.steps[i]]; this._save(); };
      const lc = this._lightCtl(d, s.command, s, () => this._save());
      if (lc) lc.classList.add("full");
      return h("li", { class: "grow r-etape" }, h("strong", { class: "stp" }, d ? d.name : "(appareil supprimé)"), h("div", {}, cmd, dl),
        h("div", { class: "att" }, "puis attendre", del, "s"),
        h("div", { class: "btns" }, h("button", { class: "x", "aria-label": "Monter", onclick: () => mv(-1) }, "↑"), h("button", { class: "x", "aria-label": "Descendre", onclick: () => mv(1) }, "↓"),
          h("button", { class: "x", "aria-label": "Retirer", onclick: () => { a.steps.splice(i, 1); this._save(); } }, "✕")), lc);
    }));
    steps.className = "lst";
    const pick = h("select", { "aria-label": "Ajouter une étape" }, h("option", { value: "" }, "Ajouter une étape (appareil)…"),
      ...this._cfg.devices.map(d => h("option", { value: d.id }, d.name)));
    pick.addEventListener("change", () => { if (pick.value) { const d = this._cfg.devices.find(x => x.id === pick.value), pw = d.power || {}; a.steps.push({ device: pick.value, command: estLot(d) ? "Allumer" : (pw.type === "discrete" && pw.on && pw.on[0]) || (pw.toggle && pw.toggle[0]) || "Power" }); this._save(); } });
    const seqInfo = [];
    if (a.origin_id != null && !perso) {
      seqInfo.push(h("p", { class: "mut" }, "Séquence de la télécommande (Harmony), jouée par Home Assistant" + (a.steps.length ? ", puis les étapes Home Assistant ci-dessous" : "") + " :"),
        h("ol", { class: "mut" }, ...(seqLot.length ? seqLot.map(st => h("li", {}, nomDev(st.device) + " → " + st.command + (st.delay ? " (attendre " + st.delay / 1000 + " s)" : ""))) : [h("li", {}, "(aucune)")])),
        h("button", { class: "sec", disabled: !this._lotInfo, onclick: () => { a.steps = seqLot.map(st => ({ ...st })).concat(a.steps); this._save(); } }, "Personnaliser cette séquence"));
    } else if (a.origin_id != null) {
      seqInfo.push(h("p", { class: "mut" }, "Séquence personnalisée : les appareils allumés qui n'y figurent pas sont éteints, puis les étapes sont jouées dans l'ordre. Commandes spéciales : Allumer, Éteindre, Entrée : …, App : … (Apple TV)."),
        h("button", { class: "sec", onclick: () => { a.steps = a.steps.filter(st => !estLot(this._cfg.devices.find(x => x.id === st.device))); this._save(); } }, "Revenir à la séquence de la télécommande"));
    }
    // image perso (comme celles faites avec l'app sur le Mac) : 70 × 70 et 40 × 40, quelques Ko
    const fimg = h("input", { type: "file", accept: "image/*", "aria-label": "Image perso de l'activité", style: "display:none" });
    fimg.addEventListener("change", async () => {
      const f = fimg.files && fimg.files[0]; if (!f) return;
      try {
        const url = URL.createObjectURL(f), img = new Image();
        await new Promise((ok, ko) => { img.onload = ok; img.onerror = ko; img.src = url; });
        a.image = { png: this._fit(img, 70, 70, 9000), small: this._fit(img, 40, 40, 4000) };
        URL.revokeObjectURL(url); this._save();
      } catch (e) { this._err = "Image illisible."; this._render(); }
    });
    const up = h("button", { class: "sec", onclick: () => fimg.click() }, a.image ? "Changer l'image perso" : "Image perso…");
    const rm = a.image ? h("button", { class: "sec", onclick: () => { delete a.image; this._save(); } }, "Retirer l'image") : null;
    return h("section", { class: "card wide" }, h("label", {}, "Nom", name), h("div", { class: "inl" }, this._actIcon(a, 56), chg, up, rm, fimg), this._pickIcon ? this._iconGrid(a.icon, g => { a.icon = g; delete a.image; this._pickIcon = false; this._save(); }) : null,
      h("h3", {}, "Séquence d'allumage"), ...seqInfo, steps, pick,
      h("h3", {}, "Touches d'écran"), this._screenEditor(a, info),
      h("h3", {}, "Touches physiques"), this._keysEditor(a),
      h("h3", {}, "Changement d'activité"),
      h("label", { class: "inl" }, (() => { const cb = h("input", { type: "checkbox", "aria-label": "Laisser allumé" });
        cb.checked = !!a.keep_on; cb.addEventListener("change", () => { a.keep_on = cb.checked; this._save(); }); return cb; })(),
        h("span", {}, "Laisser ses appareils Home Assistant allumés quand je lance une autre activité (« Off » les éteint)")),
      h("h3", {}, "Ordre sur la télécommande"),
      h("p", { class: "mut" }, "Glisse les tuiles des activités pour les réordonner (ou utilise ces boutons, par exemple sur téléphone)."),
      h("div", { class: "inl" },
        h("button", { "aria-label": "Avancer l'activité", onclick: () => this._moveAct(a, -1) }, "← Avancer"),
        h("span", { class: "mut" }, "Position " + (this._cfg.activities.indexOf(a) + 1) + " / " + this._cfg.activities.length),
        h("button", { "aria-label": "Reculer l'activité", onclick: () => this._moveAct(a, 1) }, "Reculer →")),
      h("button", { class: "danger", onclick: () => { this._cfg.activities = this._cfg.activities.filter(x => x !== a); this._sel = null; this._save(); } }, "Supprimer l'activité"));
  }

  // ----- Appareils : renommer, supprimer, ajouter (fabricant → type → modèle)
  _devices() {
    const kind = devKind;
    const st = (this._hass && this._hass.states) || {}, STATE = { on: "allumé", off: "éteint", unavailable: "indisponible" };
    const cards = this._cfg.devices.map(d => {
      const used = this._cfg.activities.filter(a => a.steps.some(s => s.device === d.id)).length;
      const live = d.type === "ha" && st[d.ha_entity] ? st[d.ha_entity].state : "";
      const bd = [d.type === "ha" ? d.ha_entity : [d.maker, DEVTYPES[d.type]].filter(Boolean).join(" · "), d.commands.length + " commande(s)",
        used ? "dans " + used + " activité(s)" : "inutilisé", live ? (STATE[live] || live) : ""].filter(Boolean);
      return h("div", { class: "dcard" },
        h("div", { class: "dtop" }, h("span", { class: "ico" }, icon(kind(d), 24)), h("div", { class: "dname" }, d.name)),
        h("div", { class: "bds" }, ...bd.map((t, k) => h("span", { class: "bd" + (live === "on" && k === bd.length - 1 ? " live" : "") }, t))),
        h("div", { class: "dfoot" }, h("small", {}, d.type === "ha" ? "Piloté via Home Assistant" : (d.model || "")),
          h("div", { class: "inl" }, h("button", { class: "sec", onclick: () => { this._editDev = d.id; this._adding = false; this._render(); } }, "Modifier"),
            h("button", { class: "danger", onclick: () => {
              this._cfg.devices = this._cfg.devices.filter(x => x !== d); if (this._editDev === d.id) this._editDev = null;
              this._cfg.activities.forEach(a => a.steps = a.steps.filter(s => s.device !== d.id)); this._save(); } }, "Supprimer"))));
    });
    const head = h("div", { class: "dhead" }, h("h2", {}, "Mes appareils ", h("small", {}, "(" + this._cfg.devices.length + ")")),
      this._adding ? null : h("button", { class: "pri", onclick: () => { this._adding = true; this._addTab = this._addTab || "ir"; this._render(); } }, "+ Ajouter un appareil"));
    return h("div", { class: "split" }, h("div", { class: "dcol" }, head,
      cards.length ? h("div", { class: "dgrid" }, ...cards) : h("p", { class: "mut" }, "Aucun appareil. Ajoute une télé, un lecteur ou une lumière.")),
      this._adding ? this._addDialog() : this._cfg.devices.find(x => x.id === this._editDev) ? this._devEditor(this._cfg.devices.find(x => x.id === this._editDev)) : null);
  }
  _devEditor(d) {
    const isHa = d.type === "ha", save = () => this._save(), p = d.power = d.power || {};
    const nm = h("input", { value: d.name, maxlength: 80, "aria-label": "Nom de l'appareil" });
    nm.addEventListener("change", () => { d.name = nm.value.trim() || d.name; save(); });
    const parts = [h("h3", {}, "Modifier l'appareil"), h("label", {}, "Nom", nm),
      h("h3", {}, "Icône"), h("div", { class: "igrid" }, ...DEV_ICONS.map(([k, l]) => h("button", { class: "ib" + (devKind(d) === k ? " on" : ""), title: l, "aria-label": "Icône " + l, onclick: () => { d.icon = k; save(); } }, icon(k, 26))))];
    if (isHa) {
      const dom = (d.ha_entity || "").split(".")[0], es = this._haEntities().filter(e => e.dom === dom);
      if (es.length) {
        const s = h("select", { "aria-label": "Entité Home Assistant" }, ...es.map(e => h("option", { value: e.id, selected: e.id === d.ha_entity }, e.name + " · " + e.id)));
        s.addEventListener("change", () => { d.ha_entity = d.model = s.value; save(); });
        parts.push(h("label", {}, "Entité Home Assistant (même type)", s));
      } else parts.push(h("small", {}, "Entité : " + d.ha_entity));
    } else parts.push(h("small", {}, [d.maker, d.model].filter(Boolean).join(" · ")));
    if (isHa && (d.ha_entity || "").startsWith("light.")) parts.push(h("p", { class: "mut" }, "Luminosité et couleur se règlent dans l'activité : ouvre une activité qui contient cette lumière, sous son étape « Allumer »."));
    parts.push(h("h3", {}, "Commandes"));
    const rename = (c, v) => {
      const old = c.name; c.name = v.trim() || old;
      this._cfg.activities.forEach(a => a.steps.forEach(s => { if (s.device === d.id && s.command === old) s.command = c.name; }));
      ["on", "off", "toggle"].forEach(k => { p[k] = (p[k] || []).map(x => x === old ? c.name : x); }); save();
    };
    parts.push(h("ol", {}, ...d.commands.map((c, i) => {
      const n = h("input", { value: c.name, maxlength: 80, "aria-label": "Nom de la commande" });
      n.addEventListener("change", () => rename(c, n.value));
      return h("li", {}, n, h("small", { class: "kc", title: c.ir || c.keycode || "" }, c.ir ? irLabel(c.ir) : (c.keycode || "sans code")),
        c.ir ? h("button", { class: "sec", title: "Émettre ce code par le hub", onclick: () => this._essayerIr(c.ir) }, "Essayer") : null,
        h("button", { class: "x", "aria-label": "Supprimer la commande", onclick: () => { d.commands.splice(i, 1); save(); } }, "✕"));
    })));
    if (!isHa) {
      const E = this._apEd = this._apEd && this._apEd.dev === d.id ? this._apEd : { dev: d.id, nom: "", busy: false, msg: "" };
      const ln = h("input", { value: E.nom, placeholder: "Nom de la commande à apprendre", "aria-label": "Nom de la commande à apprendre", maxlength: 80 });
      ln.addEventListener("input", () => { E.nom = ln.value; });
      parts.push(h("div", { class: "inl" }, ln, h("button", { class: "sec", disabled: E.busy, title: "Le hub écoute son récepteur IR 15 s : appuie sur la touche de l'ancienne télécommande",
        onclick: async () => {
          if (!E.nom.trim()) { E.msg = "Donne d'abord un nom à la commande."; this._render(); return; }
          E.busy = true; E.msg = "Vise le récepteur du hub et appuie sur la touche…"; this._render();
          try {
            const r = await this._hass.callWS({ type: "harmonie/ir_apprendre", secondes: 15 });
            const ex = d.commands.find(c => c.name === E.nom.trim());
            if (ex) { ex.ir = r.ir; } else d.commands.push({ name: E.nom.trim(), keycode: "", ir: r.ir });
            E.msg = "Appris : " + irLabel(r.ir); E.nom = ""; save();
          } catch (e) { E.msg = "Apprentissage impossible : " + (e.message || e.code || e); }
          E.busy = false; this._render();
        } }, E.busy ? "Écoute…" : "Apprendre")));
      if (E.msg) parts.push(h("small", { class: "mut", role: "status" }, E.msg));
    }
    const an = h("input", { placeholder: "Nouvelle commande", "aria-label": "Nom de la nouvelle commande", maxlength: 80 });
    const ak = h("input", { placeholder: "Code (facultatif)", "aria-label": "Code de la nouvelle commande", maxlength: 160 });
    parts.push(h("div", { class: "inl" }, an, ak, h("button", { class: "sec", onclick: () => { if (an.value.trim()) { d.commands.push({ name: an.value.trim(), keycode: ak.value.trim() }); save(); } } }, "Ajouter")));
    const setP = (k, v) => { p[k] = v ? [v] : []; p.type = (p.on && p.on.length && p.off && p.off.length) ? "discrete" : (p.toggle && p.toggle.length) ? "toggle" : ""; save(); };
    const ps = (label, k) => { const s = h("select", { "aria-label": label }, h("option", { value: "" }, "Aucune"), ...d.commands.map(c => h("option", { value: c.name, selected: (p[k] || [])[0] === c.name }, c.name)));
      s.addEventListener("change", () => setP(k, s.value)); return h("label", {}, label, s); };
    parts.push(h("h3", {}, "Alimentation"), ps("Commande d'allumage", "on"), ps("Commande d'extinction", "off"), ps("Commande bascule (une seule touche)", "toggle"));
    if ((d.inputs || []).length) parts.push(h("h3", {}, "Entrées"), h("ol", {}, ...d.inputs.map((e, i) => h("li", {}, h("span", { class: "stp" }, e.name),
      h("button", { class: "x", "aria-label": "Supprimer l'entrée", onclick: () => { d.inputs.splice(i, 1); save(); } }, "✕")))));
    parts.push(h("button", { class: "pri", onclick: () => { this._editDev = null; this._render(); } }, "Terminer"));
    return h("section", { class: "card wide" }, ...parts);
  }
  async _arch(path) {
    const r = await fetch(ARCHIVE + path.split("/").map(encodeURIComponent).join("/"));
    if (!r.ok) throw new Error("archive " + r.status);
    return r.json();
  }
  _haEntities() {
    const H = this._hass || {}, st = H.states || {}, reg = H.entities || {}, dv = H.devices || {}, ar = H.areas || {};
    return Object.keys(st).filter(e => HA_DOM[e.split(".")[0]] && !(reg[e] && (reg[e].hidden || reg[e].entity_category))).map(e => {
      const r = reg[e] || {}, d = dv[r.device_id] || {}, aid = r.area_id || d.area_id || "";
      return { id: e, name: (st[e].attributes || {}).friendly_name || e, dom: e.split(".")[0], area: aid, areaName: (ar[aid] || {}).name || "Sans pièce" };
    });
  }
  _addHaDevice() {
    const F = this._haf = this._haf || { area: "", dom: "", q: "", sel: new Set() };
    const all = this._haEntities(), done = new Set(this._cfg.devices.map(d => d.ha_entity));
    const match = e => (!F.area || e.area === (F.area === "__none" ? "" : F.area)) && (!F.dom || e.dom === F.dom) && (e.name + " " + e.id).toLowerCase().includes(F.q.toLowerCase());
    const chip = (label, on, fn) => h("button", { class: "chip" + (on ? " on" : ""), onclick: fn }, label);
    const areas = [...new Map(all.map(e => [e.area, e.areaName])).entries()].sort((a, b) => (a[0] ? 0 : 1) - (b[0] ? 0 : 1) || a[1].localeCompare(b[1]));
    const doms = Object.keys(HA_DOM).filter(d => all.some(e => e.dom === d));
    const set = (k, v) => { F[k] = v; this._render(); };
    const box = h("div", { class: "hal" }), btn = h("button", { class: "pri", onclick: () => {
      all.filter(e => F.sel.has(e.id)).forEach(e => this._cfg.devices.push(this._mkHa(e.id, e.name)));
      this._adding = false; this._haf = null; this._save(); } }, "");
    const fill = () => {
      const rows = all.filter(match), groups = new Map();
      rows.forEach(e => { if (!groups.has(e.areaName)) groups.set(e.areaName, []); groups.get(e.areaName).push(e); });
      const keys = [...groups.keys()].sort((a, b) => (a === "Sans pièce") - (b === "Sans pièce") || a.localeCompare(b));
      box.replaceChildren(...(keys.length ? keys.map(g => h("div", {}, h("h4", {}, g), ...groups.get(g).sort((a, b) => a.name.localeCompare(b.name)).map(e => {
        const c = h("input", { type: "checkbox", checked: F.sel.has(e.id) || done.has(e.id), disabled: done.has(e.id) });
        c.addEventListener("change", () => { if (c.checked) F.sel.add(e.id); else F.sel.delete(e.id); fill(); });
        return h("label", { class: "chk" }, c, e.name, h("small", {}, done.has(e.id) ? "déjà ajouté" : HA_DOM[e.dom]));
      }))) : [h("p", { class: "mut" }, "Aucune entité ne correspond.")]));
      btn.textContent = F.sel.size ? "Ajouter " + F.sel.size + " appareil(s)" : "Sélectionne des entités"; btn.disabled = !F.sel.size;
    };
    const q = h("input", { value: F.q, placeholder: "Chercher (ex. salon, lampe)", "aria-label": "Chercher une entité" });
    q.addEventListener("input", () => { F.q = q.value; fill(); });
    fill();
    if (!all.length) return h("div", { class: "pick" }, h("p", { class: "mut" }, "Aucune entité disponible (Home Assistant non joint)."),
      h("button", { class: "danger", onclick: () => { this._adding = false; this._render(); } }, "Annuler"));
    return h("div", { class: "pick" }, q,
      h("small", {}, "Pièce"), h("div", { class: "chips" }, chip("Toutes", !F.area, () => set("area", "")), ...areas.map(([id, n]) => chip(n, F.area === (id || "__none"), () => set("area", id || "__none")))),
      h("small", {}, "Type"), h("div", { class: "chips" }, chip("Tous", !F.dom, () => set("dom", "")), ...doms.map(d => chip(HA_DOM[d], F.dom === d, () => set("dom", d)))),
      box, h("div", { class: "wnav" }, h("button", { class: "danger", onclick: () => { this._adding = false; this._haf = null; this._render(); } }, "Annuler"), btn));
  }
  _mkHa(entity, name) {
    const dom = entity.split(".")[0];
    const C = { light: ["Allumer", "Éteindre", "Basculer", "Luminosité +", "Luminosité -"], scene: ["Activer"], script: ["Lancer"], cover: ["Ouvrir", "Fermer", "Stop"],
      fan: ["Allumer", "Éteindre", "Basculer"], switch: ["Allumer", "Éteindre", "Basculer"], input_boolean: ["Allumer", "Éteindre", "Basculer"], climate: ["Allumer", "Éteindre"] }[dom] || ["Allumer", "Éteindre"];
    const svc = { "Allumer": "turn_on", "Éteindre": "turn_off", "Basculer": "toggle", "Activer": "turn_on", "Lancer": "turn_on", "Ouvrir": "open_cover", "Fermer": "close_cover", "Stop": "stop_cover", "Luminosité +": "brightness_up", "Luminosité -": "brightness_down" };
    const on = C.find(c => ["Allumer", "Activer", "Lancer", "Ouvrir"].includes(c)), off = C.find(c => ["Éteindre", "Fermer"].includes(c));
    return { id: uid(), name, maker: "Home Assistant", model: entity, type: "ha", ha_entity: entity,
      commands: C.map(c => ({ name: c, keycode: "ha:" + dom + "." + svc[c] })), inputs: [],
      power: { type: off ? "discrete" : "", on: on ? [on] : [], off: off ? [off] : [], toggle: C.includes("Basculer") ? ["Basculer"] : [] } };
  }
  // Appareil piloté par le clavier Bluetooth du hub (option « bluetooth: ble » ou « classique ») :
  // chaque commande « bt:<touche> » passe par le service harmonie.bt_touche.
  _addBtDevice() {
    const st = (this._hass || {}).states || {};
    const capteur = Object.keys(st).find(e => /^binary_sensor\..*_bluetooth_connecte$/.test(e));
    const TYPES = { pc: ["PC media center", "pc", "Ordinateur (Linux, Windows)"], mac: ["Mac", "pc", "Mac (macOS)"], ps4: ["PS4", "pad", "PlayStation 4 (Bluetooth classique)"] };
    const B = this._bt = this._bt || { type: "pc", nom: TYPES.pc[0], msg: "" };
    const T = [["Haut", "haut"], ["Bas", "bas"], ["Gauche", "gauche"], ["Droite", "droite"], ["OK", "ok"], ["Retour", "retour"],
      ["Menu", "menu"], ["Accueil", "accueil"], ["Lecture/Pause", "lecture_pause"], ["Stop", "stop"], ["Suivant", "suivant"],
      ["Précédent", "precedent"], ["Avance rapide", "avance"], ["Retour rapide", "recul"], ["Volume +", "volume_plus"],
      ["Volume -", "volume_moins"], ["Muet", "muet"], ["Plein écran", "plein_ecran"], ["Espace", "espace"], ["Page précédente", "page_haut"],
      ["Page suivante", "page_bas"], ["Souris ↑", "souris_haut"], ["Souris ↓", "souris_bas"], ["Souris ←", "souris_gauche"],
      ["Souris →", "souris_droite"], ["Clic", "clic"], ["Clic droit", "clic_droit"], ["Molette ↑", "molette_haut"], ["Molette ↓", "molette_bas"]];
    const fermer = () => { this._adding = false; this._bt = null; this._render(); };
    const appairer = async () => {
      try {
        await this._hass.callService("harmonie", "bt_appairer", { secondes: 120 });
        B.msg = B.type === "ps4" ? "Le hub est visible 2 minutes : sur la PS4, Paramètres → Périphériques → Périphériques Bluetooth, choisissez « Harmonie »."
          : B.type === "mac" ? "Le hub est visible 2 minutes : sur le Mac, Réglages Système → Bluetooth, choisissez « Harmonie ». Fermez ensuite l'« Assistant réglages clavier » (bouton rouge) : il est inutile ici."
          : "Le hub est visible 2 minutes : sur le PC, ajoutez un appareil Bluetooth et choisissez « Harmonie ».";
      } catch (e) { B.msg = "Échec : " + (e.message || e); }
      this._render();
    };
    const ajouter = () => {
      this._cfg.devices.push({ id: uid(), name: B.nom.trim() || TYPES[B.type][0], maker: "Bluetooth", model: B.type === "ps4" ? "PS4" : B.type === "mac" ? "Mac" : "Clavier Bluetooth",
        type: "ha", icon: TYPES[B.type][1], ha_entity: capteur, commands: T.map(([n, k]) => ({ name: n, keycode: "bt:" + k })), inputs: [],
        power: { type: "", on: [], off: [], toggle: [] } });
      this._adding = false; this._bt = null; this._save();
    };
    if (!capteur) return h("div", { class: "pick" }, h("p", { class: "warn" },
      "Le Bluetooth du hub n'est pas activé. Dans le YAML ESPHome du hub, mettez « bluetooth: ble » (PC, Mac : conseillé, moins de mémoire) ou « bluetooth: classique » (PS4) sous harmonie_hub et ajoutez les actions bt_touche, bt_appairer et bt_oublier (voir esphome/harmonie-hub.yaml du dépôt), puis reflashez."),
      h("button", { class: "danger", onclick: fermer }, "Annuler"));
    const conn = st[capteur].state === "on";
    const nom = h("input", { value: B.nom, "aria-label": "Nom de l'appareil" });
    nom.addEventListener("input", () => { B.nom = nom.value; });
    return h("div", { class: "pick" },
      h("small", {}, "Appareil"), h("div", { class: "chips" }, ...Object.entries(TYPES).map(([k, t]) =>
        h("button", { class: "chip" + (B.type === k ? " on" : ""), onclick: () => { if (B.nom === TYPES[B.type][0]) B.nom = t[0]; B.type = k; this._render(); } }, t[2]))),
      h("small", {}, "Nom"), nom,
      h("p", { class: "mut" }, conn ? "Un appareil est connecté au hub." : "Aucun appareil connecté. Appairez-le une fois : il se reconnecte ensuite tout seul au hub."),
      h("button", { onclick: appairer }, "Rendre le hub visible (2 min)"),
      B.msg ? h("p", { class: "mut", role: "status" }, B.msg) : null,
      h("p", { class: "mut" }, B.type === "ps4" ? "La PS4 demande « bluetooth: classique ». Le hub navigue dans les menus et pilote la vidéo ; la manette reste nécessaire pour allumer la console, et certaines applications ignorent le clavier."
        : "Le hub se présente comme un clavier avec touches multimédia et une souris. Dans les activités de cet appareil, la télécommande affiche un trackpad (son écran prévu pour la Wii, ouvert par la poignée sous les touches d'écran) : un toucher clique, le bouton Home fait un clic droit. Le pointeur se déplace avec les gestes et les touches souris : le trackpad de la télécommande tronque ses déplacements. Un seul appareil connecté à la fois."),
      h("div", { class: "wnav" }, h("button", { class: "danger", onclick: fermer }, "Annuler"),
        h("button", { class: "pri", onclick: ajouter }, "Ajouter")));
  }
  // Fenêtre modale : fond assombri, Échap ou clic à côté pour fermer.
  _addDialog() {
    const close = () => { this._adding = false; this._ar = null; this._haf = null; this._pb = null; this._ap = null; this._render(); };
    const tab = (k, l) => h("button", { class: "chip" + (this._addTab === k ? " on" : ""), onclick: () => { this._addTab = k; this._render(); } }, l);
    const body = this._addTab === "ha" ? this._addHaDevice() : this._addTab === "bt" ? this._addBtDevice()
      : this._addTab === "pub" ? this._addPublic() : this._addTab === "app" ? this._addLearn() : this._addDevice();
    const dlg = h("div", { class: "dlg", role: "dialog", "aria-modal": "true", "aria-label": "Ajouter un appareil" },
      h("div", { class: "dhd" }, h("h2", {}, "Ajouter un appareil"), h("button", { class: "x", "aria-label": "Fermer", onclick: close }, "✕")),
      h("div", { class: "chips" }, tab("ir", "Télé, hi-fi, lecteurs…"), tab("pub", "Autres bases (Flipper, irdb)"), tab("app", "Apprendre un code"),
        tab("ha", "Home Assistant (lumières, prises…)"), tab("bt", "Bluetooth (PC, Mac, PS4)")), body);
    const ovl = h("div", { class: "ovl", onclick: e => { if (e.target === ovl) close(); } }, dlg);
    this._installEsc();
    return ovl;
  }
  // Bases publiques : Flipper-IRDB (fichiers .ir par modèle) et irdb (protocole + valeurs).
  // Le navigateur lit les fichiers ; Home Assistant les convertit (irsig.py).
  _addPublic() {
    const P = this._pb = this._pb || { src: "flipper", q: "", lists: {}, busy: "", err: "", pick: null };
    const render = () => this._render();
    const run = async (msg, fn) => { P.busy = msg; P.err = ""; render(); try { await fn(); } catch (e) { P.err = (e.message || e.code || e) + ""; } P.busy = ""; render(); };
    const SRC = {
      flipper: { nom: "Flipper-IRDB", aide: "Appareils nommés par modèle (Catégorie / Marque / Modèle).",
        liste: async () => { const r = await fetch("https://api.github.com/repos/Lucaslhm/Flipper-IRDB/git/trees/main?recursive=1"); if (!r.ok) throw new Error("Flipper-IRDB " + r.status);
          return (await r.json()).tree.filter(x => x.type === "blob" && x.path.endsWith(".ir")).map(x => x.path); },
        url: p => "https://raw.githubusercontent.com/Lucaslhm/Flipper-IRDB/main/" + p.split("/").map(encodeURIComponent).join("/") },
      irdb: { nom: "irdb", aide: "Jeux de codes par fabricant et type (protocole, device, subdevice).",
        liste: async () => { const r = await fetch("https://cdn.jsdelivr.net/gh/probonopd/irdb@master/codes/index"); if (!r.ok) throw new Error("irdb " + r.status);
          return (await r.text()).split("\n").map(x => x.trim()).filter(x => x.endsWith(".csv")); },
        url: p => "https://cdn.jsdelivr.net/gh/probonopd/irdb@master/codes/" + p.split("/").map(encodeURIComponent).join("/") },
    };
    const S = SRC[P.src];
    if (!P.lists[P.src] && !P.busy && !P.err) run("Chargement de " + S.nom + "…", async () => { P.lists[P.src] = await S.liste(); });
    const norm = t => String(t || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
    const choisir = path => run("Lecture du fichier…", async () => {
      const r = await fetch(S.url(path)); if (!r.ok) throw new Error("fichier " + r.status);
      const conv = await this._hass.callWS({ type: "harmonie/ir_convertir", format: P.src, texte: await r.text() });
      const seg = path.replace(/\.(ir|csv)$/, "").split("/");
      const maker = P.src === "flipper" ? (seg[1] || "") : (seg[0] || "");
      const model = P.src === "flipper" ? seg.slice(2).join(" ") : seg.slice(1).join(" ");
      P.pick = { path, maker, model, name: (maker + " " + model).trim().slice(0, 80), commands: conv.commandes, ignorees: conv.ignorees };
    });
    const q = h("input", { value: P.q, placeholder: "Marque et modèle (ex. Samsung UE40, Yamaha RX)", "aria-label": "Rechercher dans " + S.nom });
    const box = h("div", { class: "pl" }), foot = h("small", { class: "mut" });
    const fill = () => {
      const w = norm(P.q).split(/\s+/).filter(Boolean), all = P.lists[P.src] || [];
      const rows = w.length ? all.filter(p => w.every(x => norm(p).includes(x))) : [];
      box.replaceChildren(...rows.slice(0, 200).map(p => h("button", { class: "pi" + (P.pick && P.pick.path === p ? " sel" : ""), onclick: () => choisir(p) },
        h("span", {}, p.replace(/\.(ir|csv)$/, "").split("/").join(" · ")))));
      foot.textContent = !all.length ? "" : !w.length ? all.length + " fichiers : tape une marque ou un modèle" : rows.length + " résultat(s)" + (rows.length > 200 ? " : 200 affichés" : "");
    };
    q.addEventListener("input", () => { P.q = q.value; fill(); });
    fill();
    const k = P.pick;
    let detail = h("p", { class: "mut pad" }, "Choisis un fichier dans la liste.");
    if (k) {
      const nm = h("input", { value: k.name, maxlength: 80, "aria-label": "Nom de l'appareil" });
      nm.addEventListener("input", () => { k.name = nm.value; });
      detail = h("div", { class: "pcol" }, h("small", { class: "ct" }, "Appareil"), nm,
        h("small", { class: "mut" }, k.commands.length + " commande(s) utilisable(s)" + (k.ignorees.length ? ", " + k.ignorees.length + " ignorée(s) (protocole non pris en charge)" : "")),
        h("div", { class: "pl" }, ...k.commands.map(c => h("div", { class: "inl" }, h("span", { class: "grow" }, c.name), h("small", { class: "kc" }, irLabel(c.ir)),
          h("button", { class: "sec", onclick: () => this._essayerIr(c.ir) }, "Essayer")))));
    }
    const ajouter = () => {
      const cmds = k.commands.map(c => ({ name: c.name, keycode: "", ir: c.ir }));
      this._cfg.devices.push({ id: uid(), name: k.name.trim() || k.model, maker: k.maker, model: k.model, type: "", ha_entity: "", commands: cmds, inputs: [], power: devinerAlim(cmds) });
      this._pb = null; this._adding = false; this._save();
    };
    return h("div", { class: "pick" },
      h("div", { class: "chips" }, ...Object.entries(SRC).map(([key, v]) => h("button", { class: "chip" + (P.src === key ? " on" : ""), onclick: () => { P.src = key; P.pick = null; P.err = ""; render(); } }, v.nom))),
      h("small", { class: "mut" }, S.aide + " Les codes y sont moins sûrs que dans l'archive Harmony : essaie-les avant d'ajouter."),
      P.busy ? h("p", { class: "mut" }, P.busy) : null,
      P.err ? h("p", { class: "err", role: "alert" }, P.err, " ", h("button", { class: "sec", onclick: () => { P.err = ""; render(); } }, "Réessayer")) : null,
      h("div", { class: "pick3 pick2" }, h("div", { class: "pcol" }, h("small", { class: "ct" }, "Fichier"), q, box, foot), detail),
      h("div", { class: "wnav" }, h("span", { class: "grow" }), h("button", { class: "danger", onclick: () => { this._pb = null; this._adding = false; render(); } }, "Annuler"),
        h("button", { class: "pri", disabled: !(k && k.commands.length), onclick: ajouter }, "Ajouter l'appareil")));
  }
  // Apprentissage : le hub capte les codes d'une ancienne télécommande (récepteur IR sur l'ESP),
  // Home Assistant les reconnaît et cherche le modèle dans l'archive des codes Harmony.
  _addLearn() {
    const A = this._ap = this._ap || { name: "", cur: "", cmds: [], busy: false, msg: "", sugg: null, noms: {} };
    const render = () => this._render();
    const suggestions = async () => {
      try {
        const r = await this._hass.callWS({ type: "harmonie/ir_suggestions", signaux: A.cmds.map(c => c.ir), nom: A.name });
        A.sugg = r.modeles || []; A.noms = r.noms || {};
      } catch (e) { A.sugg = []; A.msg = "Recherche du modèle impossible : " + (e.message || e.code || e); }
      render();
    };
    const apprendre = async () => {
      A.busy = true; A.msg = "Vise le récepteur du hub et appuie sur la touche de l'ancienne télécommande…"; render();
      try {
        const r = await this._hass.callWS({ type: "harmonie/ir_apprendre", secondes: 15 });
        A.cmds.push({ name: A.cur.trim() || "Commande " + (A.cmds.length + 1), ir: r.ir });
        A.msg = r.reconnu ? "Reconnu : " + r.reconnu.protocole + " (appareil " + r.reconnu.D + ", commande " + r.reconnu.F + ")." : "Code enregistré tel quel (protocole non reconnu).";
        A.cur = ""; A.busy = false; render(); await suggestions(); return;
      } catch (e) { A.msg = "Apprentissage impossible : " + (e.message || e.code || e); }
      A.busy = false; render();
    };
    const utiliserModele = async m => {
      A.busy = true; A.msg = "Chargement de " + m.maker + " " + m.model + "…"; render();
      try {
        const makers = await this._arch("index.json"), mk = makers.find(x => x.n === m.maker);
        if (!mk) throw new Error("fabricant absent de l'archive");
        const models = await this._arch("devices/" + mk.s + "/index.json"), mm = models.find(x => x.id === m.id);
        if (!mm) throw new Error("modèle absent de l'archive");
        const dv = await this._arch("devices/" + mk.s + "/" + mm.f), cs = dv.codeset ? await this._arch(dv.codeset) : { commands: [] };
        const cmds = (cs.commands || []).map(c => ({ name: c.name, keycode: c.keycode }));
        // les codes appris absents du modèle sont gardés
        A.cmds.filter(c => !cmds.some(x => x.name === c.name)).forEach(c => cmds.push({ name: c.name, keycode: "", ir: c.ir }));
        this._cfg.devices.push({ id: uid(), name: A.name.trim() || (m.maker + " " + (dv.model || m.model)).trim(), maker: m.maker, model: (dv.model || m.model).trim(),
          type: String(dv.deviceType || ""), ha_entity: "", commands: cmds, power: dv.power || {},
          inputs: ((dv.inputs || {}).list || []).map(i => ({ name: i.name, commands: (i.commands || []).map(x => typeof x === "string" ? x : (x && x.delayMs != null ? x.delayMs : null)).filter(x => x != null) })) });
        this._ap = null; this._adding = false; this._save(); return;
      } catch (e) { A.msg = "Modèle introuvable : " + (e.message || e); }
      A.busy = false; render();
    };
    const nm = h("input", { value: A.name, placeholder: "Nom de l'appareil (ex. Ampli Yamaha)", maxlength: 80, "aria-label": "Nom de l'appareil" });
    nm.addEventListener("input", () => { A.name = nm.value; });
    const cn = h("input", { value: A.cur, placeholder: "Nom de la touche (ex. Power, VolumeUp)", maxlength: 80, "aria-label": "Nom de la touche à apprendre" });
    cn.addEventListener("input", () => { A.cur = cn.value; });
    cn.addEventListener("keydown", e => { if (e.key === "Enter" && !A.busy) apprendre(); });
    const liste = h("div", { class: "pl" }, ...A.cmds.map((c, i) => {
      const n = h("input", { value: c.name, maxlength: 80, "aria-label": "Nom de la commande apprise" });
      n.addEventListener("change", () => { c.name = n.value.trim() || c.name; });
      const prop = A.noms[c.ir];
      return h("div", { class: "inl" }, n, h("small", { class: "kc" }, irLabel(c.ir)),
        prop && prop !== c.name ? h("button", { class: "sec", title: "Nom de cette touche dans l'archive Harmony", onclick: () => { c.name = prop; render(); } }, "→ " + prop) : null,
        h("button", { class: "sec", onclick: () => this._essayerIr(c.ir) }, "Essayer"),
        h("button", { class: "x", "aria-label": "Retirer", onclick: () => { A.cmds.splice(i, 1); render(); if (A.cmds.length) suggestions(); else A.sugg = null; } }, "✕"));
    }));
    const sugg = A.sugg == null ? h("p", { class: "mut pad" }, "Après le premier code appris, les modèles qui l'envoient apparaissent ici.")
      : !A.sugg.length ? h("p", { class: "mut pad" }, "Aucun modèle de l'archive n'envoie ces codes : ajoute l'appareil avec les codes appris.")
      : h("div", { class: "pl" }, ...A.sugg.map(m => h("button", { class: "pi", disabled: A.busy, onclick: () => utiliserModele(m), title: "Ajouter ce modèle avec toutes ses commandes" },
          h("span", {}, m.maker + " " + m.model), h("small", {}, (m.type || "") + " · " + m.trouves + "/" + A.cmds.length + " code(s)"))));
    const ajouter = () => {
      const cmds = A.cmds.map(c => ({ name: c.name, keycode: "", ir: c.ir }));
      this._cfg.devices.push({ id: uid(), name: A.name.trim() || "Appareil appris", maker: "", model: "", type: "", ha_entity: "", commands: cmds, inputs: [], power: devinerAlim(cmds) });
      this._ap = null; this._adding = false; this._save();
    };
    return h("div", { class: "pick" },
      h("small", { class: "mut" }, "Il faut un récepteur IR sur le hub (bloc « Apprentissage IR » de harmonie-hub.yaml). Apprends 2 ou 3 touches : le modèle exact est souvent retrouvé, avec toutes ses commandes."),
      h("div", { class: "pick3 pick2" },
        h("div", { class: "pcol" }, h("small", { class: "ct" }, "1 · Appareil"), nm, h("small", { class: "ct" }, "2 · Touches apprises"), h("div", { class: "inl" }, cn,
          h("button", { class: "pri", disabled: A.busy, onclick: apprendre }, A.busy ? "Écoute…" : "Apprendre")),
          A.msg ? h("small", { class: "mut", role: "status" }, A.msg) : null, liste),
        h("div", { class: "pcol" }, h("small", { class: "ct" }, "3 · Modèles qui envoient ces codes"), sugg)),
      h("div", { class: "wnav" }, h("span", { class: "grow" }), h("button", { class: "danger", onclick: () => { this._ap = null; this._adding = false; render(); } }, "Annuler"),
        h("button", { class: "pri", disabled: !A.cmds.length || A.busy, onclick: ajouter }, "Ajouter avec les codes appris")));
  }
  // Fabricant → type de matériel → modèle.
  _addDevice() {
    const A = this._ar = this._ar || { q: "", mq: "", letter: "", makers: null, maker: null, models: null, types: null, type: "", shards: {}, pick: null, busy: "", err: "" };
    const render = () => this._render();
    const run = async (msg, fn) => { A.busy = msg; A.err = ""; render(); try { await fn(); } catch (e) { A.err = "Archive injoignable : " + (e.message || e); } A.busy = ""; render(); };
    if (!A.makers && !A.busy && !A.err) run("Chargement de la base de codes…", async () => { A.makers = (await this._arch("index.json")).sort((x, y) => x.n.localeCompare(y.n, "fr", { numeric: true })); });
    // Le champ de recherche est créé une seule fois par rendu : seule la liste est refaite à chaque lettre,
    // sinon le champ perdrait le focus.
    const norm = t => String(t || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
    const natural = (a, b) => a.localeCompare(b, "fr", { numeric: true, sensitivity: "base" });
    const label = m => (m.m || "").trim() || "Modèle n°" + m.id;
    // Plusieurs mots = tous doivent être présents ; ceux qui commencent par la saisie passent devant.
    const compact = t => norm(t).replace(/[^a-z0-9]/g, "");
    const search = (rows, q, text) => {
      const w = norm(q).split(/\s+/).filter(Boolean); if (!w.length) return rows;
      const cq = compact(q), score = r => { const c = compact(text(r)); return c.startsWith(cq) ? 0 : c.includes(cq) ? 1 : norm(text(r)).startsWith(w[0]) ? 2 : 3; };
      return rows.filter(r => w.every(x => norm(text(r)).includes(x))).map((r, i) => [score(r), i, r]).sort((a, b) => a[0] - b[0] || a[1] - b[1]).map(x => x[2]);
    };
    const row = (txt, extra, on, sel) => h("button", { class: "pi" + (sel ? " sel" : ""), onclick: on }, h("span", {}, txt), extra ? h("small", {}, extra) : null);
    const col = (title, controls, box, foot) => h("div", { class: "pcol" }, h("small", { class: "ct" }, title), ...controls, box, foot ? h("small", { class: "mut" }, foot) : null);
    // Types de matériel : fichiers précalculés (Tools/Archive/types_index.py), un par initiale.
    // Si le fichier manque ou ne correspond plus à l'archive, on liste tous les modèles.
    const loadTypes = async (m, n) => {
      try {
        const k = (m.s.toLowerCase().replace(/[^a-z0-9]/g, "")[0]) || "_";
        if (!A.shards[k]) { const r = await fetch(TYPES_BASE + k + ".json"); A.shards[k] = r.ok ? await r.json() : {}; }
        const e = A.shards[k][m.s]; if (!e || e.n !== n) return null;
        const t = {};
        Object.keys(e.t).forEach(id => { let c = 0; const lab = DEVTYPES[id] || "Autre"; t[lab] = t[lab] || new Set(); e.t[id].forEach(d => t[lab].add(c += d)); });
        return t;
      } catch (e) { return null; }
    };
    const pickMaker = m => run("Chargement des modèles…", async () => {
      A.maker = m; A.pick = null; A.mq = ""; A.type = "";
      A.models = await this._arch("devices/" + m.s + "/index.json");
      A.models.forEach((x, i) => { if (x) x.__i = i; });
      A.types = await loadTypes(m, A.models.length);
      const labs = A.types ? Object.keys(A.types) : [];
      A.type = A.types ? (labs.length === 1 ? labs[0] : "") : "*";
      A.focusModels = !!A.type;
    });
    const setType = v => { A.type = v; A.mq = ""; A.pick = null; A.focusModels = true; render(); };
    // Fabricants : les plus utilisés par défaut, une barre A–Z, puis la recherche (accents et casse ignorés).
    const makersBox = h("div", { class: "pl" }), mq = h("input", { value: A.q, placeholder: "Rechercher un fabricant (ex. Sony)", "aria-label": "Rechercher un fabricant" });
    const letters = h("div", { class: "az" });
    const firstL = m => { const c = norm(m.n).replace(/[^a-z0-9]/g, "")[0] || "#"; return /[0-9]/.test(c) ? "#" : c.toUpperCase(); };
    let shown = [];
    const fillMakers = () => {
      const all = A.makers || [], q = A.q.trim();
      let rows, foot;
      if (q) { rows = search(all, q, m => m.n); foot = rows.length + " fabricant(s)"; }
      else if (A.letter) { rows = all.filter(m => firstL(m) === A.letter); foot = rows.length + " fabricant(s) en « " + A.letter + " »"; }
      else { rows = [...all].sort((a, b) => b.c - a.c).slice(0, 40); foot = "Les plus utilisés : tape un nom ou choisis une lettre pour les autres"; }
      shown = rows.slice(0, 200);
      makersBox.replaceChildren(...(shown.length ? shown.map(m => row(m.n, m.c + " modèle" + (m.c > 1 ? "s" : ""), () => pickMaker(m), A.maker && A.maker.s === m.s)) : [h("p", { class: "mut pad" }, "Aucun fabricant. Essaie une autre orthographe.")]),
        ...(rows.length > 200 ? [h("p", { class: "mut pad" }, "…et " + (rows.length - 200) + " autres : précise la recherche.")] : []));
      mfoot.textContent = foot;
      letters.replaceChildren(...["#", ..."ABCDEFGHIJKLMNOPQRSTUVWXYZ"].map(L => h("button", { class: "lt" + (A.letter === L && !A.q.trim() ? " on" : ""), "aria-label": "Fabricants en " + L,
        onclick: () => { A.letter = A.letter === L ? "" : L; A.q = ""; mq.value = ""; fillMakers(); } }, L)));
    };
    const mfoot = h("small", { class: "mut" });
    mq.addEventListener("input", () => { A.q = mq.value; fillMakers(); });
    mq.addEventListener("keydown", e => { if (e.key === "Enter" && shown[0]) pickMaker(shown[0]); });
    fillMakers();
    if (!A.maker && !A.busy) setTimeout(() => mq.focus(), 0);
    const makersCol = h("div", { class: "pcol" }, h("small", { class: "ct" }, "1 · Fabricant"), mq, letters, makersBox, mfoot);
    const loadModel = m => run("Chargement de l'appareil…", async () => {
      const dv = await this._arch("devices/" + A.maker.s + "/" + m.f);
      const cs = dv.codeset ? await this._arch(dv.codeset) : { commands: [] };
      A.pick = { f: m.f, maker: A.maker.n, model: (dv.model || m.m || label(m)).trim(), type: String(dv.deviceType || ""), power: dv.power || {},
        commands: (cs.commands || []).map(c => ({ name: c.name, keycode: c.keycode })),
        inputs: ((dv.inputs || {}).list || []).map(i => ({ name: i.name, commands: (i.commands || []).map(x => typeof x === "string" ? x : (x && x.delayMs != null ? x.delayMs : null)).filter(x => x != null) })) }; });
    let modelsCol, typesCol;
    if (!A.maker) typesCol = col("2 · Type de matériel", [], h("p", { class: "mut pad" }, "Choisis d'abord un fabricant."));
    else {
      const labs = A.types ? Object.keys(A.types).sort((a, b) => (a === "Autre") - (b === "Autre") || A.types[b].size - A.types[a].size) : [];
      const total = (A.models || []).filter(m => m && m.f).length;
      typesCol = col("2 · Type de matériel", [], h("div", { class: "pl" },
        row("Tous les types", total, () => setType("*"), A.type === "*"),
        ...labs.map(l => row(l, A.types[l].size, () => setType(l), A.type === l))),
        A.types ? "" : "Types indisponibles : tous les modèles sont listés.");
    }
    if (!A.maker) modelsCol = col("3 · Modèle", [], h("p", { class: "mut pad" }, "Choisis d'abord un fabricant."));
    else if (!A.type) modelsCol = col("3 · Modèle de " + A.maker.n, [], h("p", { class: "mut pad" }, "Choisis un type de matériel."));
    else {
      const box = h("div", { class: "pl" }), foot = h("small", { class: "mut" });
      const inp = h("input", { value: A.mq, placeholder: "Rechercher un modèle chez " + A.maker.n + " (ex. KDL-32)", "aria-label": "Rechercher un modèle" });
      let list = [];
      const fill = () => {
        const pos = A.types && A.type !== "*" ? A.types[A.type] : null;
        const all = (A.models || []).filter(m => m && m.f && (!pos || pos.has(m.__i))), q = A.mq.trim();
        // modèles nommés d'abord, dans l'ordre naturel (BDP-S190 avant BDP-S1000) ; les sans-nom à la fin
        const ordered = [...all].sort((a, b) => (!(a.m || "").trim() - !(b.m || "").trim()) || natural(label(a), label(b)));
        const rows = search(ordered, q, label); list = rows.slice(0, 300);
        box.replaceChildren(...(list.length ? list.map(m => row(label(m), "", () => loadModel(m), A.pick && A.pick.f === m.f)) : [h("p", { class: "mut pad" }, "Aucun modèle. Essaie moins de caractères, ou un autre fabricant.")]));
        foot.textContent = rows.length + " modèle(s)" + (rows.length > 300 ? " : 300 affichés, précise la recherche" : "");
      };
      inp.addEventListener("input", () => { A.mq = inp.value; fill(); });
      inp.addEventListener("keydown", e => { if (e.key === "Enter" && list[0]) loadModel(list[0]); });
      fill();
      modelsCol = col("3 · Modèle de " + A.maker.n, [inp], box, "");
      modelsCol.append(foot);
      if (A.focusModels && !A.busy) { A.focusModels = false; setTimeout(() => inp.focus(), 0); }
    }
    const k = A.pick;
    const add = h("button", { class: "pri", disabled: !k, onclick: () => { this._cfg.devices.push({ id: uid(), name: (k.maker + " " + k.model).trim(), maker: k.maker, model: k.model, type: k.type, ha_entity: "", commands: k.commands, inputs: k.inputs, power: k.power });
      this._ar = null; this._adding = false; this._save(); } }, "Ajouter l'appareil");
    const resume = k ? h("div", {}, h("b", {}, (k.maker + " " + k.model).trim()), h("br"), h("small", {}, (DEVTYPES[k.type] || "Autre") + " · " + k.commands.length + " commande(s) · " + k.inputs.length + " entrée(s)"))
      : h("small", {}, !A.maker ? "Commence par choisir un fabricant" : !A.type ? A.maker.n + " : choisis un type de matériel" : A.maker.n + " : choisis un modèle dans la liste");
    return h("div", { class: "pick" },
      A.busy ? h("p", { class: "mut" }, A.busy) : null,
      A.err ? h("p", { class: "err", role: "alert" }, A.err, " ", h("button", { class: "sec", onclick: () => { A.err = ""; render(); } }, "Réessayer")) : null,
      h("div", { class: "pick3" }, makersCol, typesCol, modelsCol),
      h("div", { class: "wnav" }, resume, h("span", { class: "grow" }),
        h("button", { class: "danger", onclick: () => { this._ar = null; this._adding = false; render(); } }, "Annuler"), add));
  }
  // ----- Boutons programmables : lecture seule pour l'instant
  _buttons() {
    return h("section", { class: "card wide" }, h("h3", {}, "Boutons programmables"),
      h("p", {}, "Chaque touche physique est associée à une commande selon l'activité ou l'appareil en cours."),
      h("p", { class: "mut" }, "Pas encore modifiable : même Harmonie indé ne fait que les lire. Éditer l'association demande de comprendre le format ButtonMap de la configuration ; c'est une étape à part."));
  }

  // ----- Réglages : seuls les réglages modifiés sont envoyés, les autres restent inchangés
  _settings() {
    const S = this._cfg.settings, items = [];
    const reset = k => h("button", { class: "x", "aria-label": "Rétablir (inchangé)", title: "Rétablir : ne plus modifier ce réglage", onclick: () => { delete S[k]; this._save(); } }, "↺");
    for (const [k, l] of Object.entries(BOOLS)) {
      const s = h("select", { "aria-label": l }, h("option", { value: "" }, "Inchangé"), h("option", { value: "true", selected: S[k] === "true" }, "Activé"), h("option", { value: "false", selected: S[k] === "false" }, "Désactivé"));
      s.addEventListener("change", () => { if (s.value) S[k] = s.value; else delete S[k]; this._save(); });
      items.push(h("div", { class: "set" }, h("b", {}, l), h("small", {}, k), s));
    }
    for (const [k, l] of Object.entries(NUMS)) {
      const i = h("input", { type: "number", min: 0, step: 1, value: S[k] ?? "", placeholder: "Inchangé", "aria-label": l });
      i.addEventListener("change", () => { if (i.value !== "") S[k] = String(Math.max(0, Math.floor(+i.value))); else delete S[k]; this._save(); });
      items.push(h("div", { class: "set" }, h("b", {}, l), h("small", {}, k), h("div", { class: "inl" }, i, S[k] != null ? reset(k) : null)));
    }
    for (const k of Object.keys(S).filter(k => !(k in BOOLS) && !(k in NUMS) && k !== "BackgroundImage" && k !== "UserImages").sort()) {
      const t = h("input", { type: "text", maxlength: 120, value: S[k], "aria-label": k });
      t.addEventListener("change", () => { S[k] = t.value; this._save(); });
      items.push(h("div", { class: "set" }, h("b", {}, k), h("small", {}, "réglage de la télécommande"), t));
    }
    return h("div", {}, h("p", { class: "mut" }, "Un réglage changé sur la télécommande remonte ici tout seul (rouvre la page pour le voir). Ceux que tu modifies ici sont envoyés à la prochaine synchronisation. Les plages de valeurs (luminosité, délai) ne sont pas encore vérifiées sur le matériel."), h("div", { class: "grid" }, ...items));
  }

  // ----- Lot : la configuration capturée sert de base ; on y applique les changements
  _lot() {
    const L = this._lotState = this._lotState || {};
    const file = h("input", { type: "file", accept: ".json,application/json", "aria-label": "Choisir un lot (responses.json)" });
    file.addEventListener("change", async () => {
      const f = file.files[0]; if (!f) return;
      L.msg = ""; L.err = "";
      try {
        if (f.size > 3_500_000) throw new Error("fichier trop gros (3,5 Mo maximum)");
        const lot = JSON.parse(await f.text());
        const r = await this._hass.callWS({ type: "harmonie/import_lot", lot });
        this._cfg = migrate({ images_perso: this._cfg.images_perso, logos: this._cfg.logos, hub: this._cfg.hub, ...r.config }); this._snap = JSON.stringify(this._cfg);
        const i = r.inventaire; L.inv = i;
        L.msg = `Lot importé : ${i.appareils} appareil(s), ${i.activites} activité(s), ${i.reglages} réglage(s).`;
      } catch (e) { L.err = "Import impossible : " + (e.message || e.code || e); }
      this._render();
    });
    const gen = h("button", { class: "pri", disabled: this._local || !L.inv, onclick: async () => {
      L.err = ""; L.msg = "";
      try { L.out = await this._hass.callWS({ type: "harmonie/export_lot" }); L.msg = "Ressources générées."; }
      catch (e) { L.err = "Génération impossible : " + (e.message || e.code || e); }
      this._render(); } }, "Générer les ressources");
    const kb = n => (n / 1024).toFixed(1) + " Ko";
    return h("section", { class: "card wide" },
      h("p", { class: "mut" }, "Le lot est la configuration capturée (fichier responses.json produit par Tools/USB/extraire-ressources.py). Il sert de base : appareils, activités et réglages y sont modifiés par identifiant, tout le reste est conservé tel quel."),
      this._local ? h("p", { class: "warn" }, "Disponible seulement dans Home Assistant.") : null,
      h("label", {}, "Importer un lot", file),
      L.msg ? h("p", { role: "status" }, L.msg) : null,
      L.err ? h("p", { class: "err", role: "alert" }, L.err) : null,
      h("div", { class: "inl" }, gen),
      L.out ? h("div", {}, h("h3", {}, "Ressources prêtes"),
        ...L.out.ressources.map(r => h("p", { class: "mut" }, r.uri.replace(/^harmony:\/\//, "") + " · " + kb(r.octets))),
        h("p", { class: "mut" }, "Le bouton « Charger dans le hub » (en haut) les envoie au hub, puis « Synchroniser » les enregistre dans la télécommande.")) : null);
  }

  // ----- Fonds d'écran : jusqu'à 6 en réserve, un seul actif. 240×320 + vignette 60×80, ≤ 20 Ko
  _wallpaper() {
    const list = this._cfg.wallpapers, act = this._cfg.wallpaper, save = () => this._save();
    const use = w => { this._cfg.wallpaper = w; save(); };
    const slot = (w, i) => {
      const on = act && w && act.image === w.image;
      return h("div", { class: "wslot" + (on ? " on" : "") + (w ? "" : " empty") },
        w ? h("button", { class: "wimg", "aria-label": "Utiliser ce fond", onclick: () => use(on ? null : w) }, h("img", { src: "data:image/png;base64," + w.image, alt: "Fond " + (i + 1) }))
          : h("div", { class: "wimg" }, h("span", {}, "+")),
        h("div", { class: "wcap" }, w ? h("small", {}, on ? "Actif · " + Math.round(w.bytes / 1000) + " Ko" : Math.round(w.bytes / 1000) + " Ko") : h("small", {}, "Libre"),
          w ? h("button", { class: "x", "aria-label": "Supprimer ce fond", onclick: () => { this._cfg.wallpapers.splice(i, 1); if (on) this._cfg.wallpaper = null; save(); } }, "✕") : null));
    };
    const file = h("input", { type: "file", accept: "image/*", "aria-label": "Choisir une image" });
    file.addEventListener("change", () => file.files[0] && this._pickImage(file.files[0]));
    const full = list.length >= MAX_WP;
    return h("section", { class: "card wide" }, h("h3", {}, "Fonds d'écran (" + list.length + " / " + MAX_WP + ")"),
      h("div", { class: "wgrid" }, ...Array.from({ length: MAX_WP }, (_, i) => slot(list[i], i))),
      h("p", { class: "mut" }, act ? "Touche une vignette pour l'activer ou la désactiver. Un seul fond est envoyé à la télécommande." : "Aucun fond actif : la télécommande garde le sien. Touche une vignette pour l'activer."),
      this._wmsg ? h("small", { role: "status" }, this._wmsg) : null,
      h("h3", {}, "Ajouter"), full ? h("p", { class: "mut" }, "Les " + MAX_WP + " emplacements sont pris : supprime un fond pour en ajouter.") : h("div", {},
        h("small", {}, "Une photo (recadrée en 240 × 320) :"), file,
        h("small", {}, "Ou un dégradé :"), h("div", { class: "chips" }, ...PRESETS.map(([n, c]) => h("button", { class: "chip pre", style: "background:linear-gradient(160deg," + c.join(",") + ");color:#fff", onclick: () => this._addPreset(n, c) }, n)))),
      h("p", { class: "mut" }, "Le nombre exact d'emplacements de l'application Logitech n'est pas confirmé : ici 6 en réserve, dont 1 actif envoyé au hub."));
  }
  // Plus grand nombre de niveaux par couleur qui tient sous 20 Ko (moins de bandes visibles).
  // logo d'une touche d'écran : 30 × 30 comme les pictogrammes de la télécommande, coins arrondis
  _logo(img, t = 30) {
    const c = document.createElement("canvas"); c.width = t; c.height = t; const x = c.getContext("2d");
    const r = Math.min(t / img.width, t / img.height), dw = img.width * r, dh = img.height * r;
    x.beginPath(); x.roundRect ? x.roundRect(0, 0, t, t, Math.round(t * 0.23)) : x.rect(0, 0, t, t); x.clip();
    x.imageSmoothingQuality = "high"; x.drawImage(img, (t - dw) / 2, (t - dh) / 2, dw, dh);
    return c.toDataURL("image/png").split(",")[1];
  }
  _fit(img, W, H, maxBytes) {
    const draw = (lv) => {
      const c = document.createElement("canvas"); c.width = W; c.height = H; const x = c.getContext("2d");
      const r = Math.max(W / img.width, H / img.height), dw = img.width * r, dh = img.height * r;
      x.imageSmoothingQuality = "high"; x.drawImage(img, (W - dw) / 2, (H - dh) / 2, dw, dh);
      const d = x.getImageData(0, 0, W, H), p = d.data, q = 255 / (lv - 1);
      for (let i = 0; i < p.length; i += 4) { p[i] = Math.round(Math.round(p[i] / q) * q); p[i + 1] = Math.round(Math.round(p[i + 1] / q) * q); p[i + 2] = Math.round(Math.round(p[i + 2] / q) * q); }
      x.putImageData(d, 0, 0); return c.toDataURL("image/png").split(",")[1];
    };
    let best = null;
    for (const lv of [24, 16, 12, 10, 8, 6, 5, 4]) { best = draw(lv); if (Math.floor(best.length * 3 / 4) <= maxBytes) break; }
    return best;
  }
  _storeWp(img, nom) {
    const image = this._fit(img, 240, 320, 20000), thumb = this._fit(img, 60, 80, 6000), bytes = Math.floor(image.length * 3 / 4);
    const w = { image, thumb, bytes, name: nom };
    this._cfg.wallpapers.push(w); this._cfg.wallpaper = w;
    this._wmsg = bytes > 20000 ? "Image trop détaillée (" + Math.round(bytes / 1000) + " Ko) : préfère une photo plus simple." : ""; this._save();
  }
  _addPreset(nom, couleurs) {
    const c = document.createElement("canvas"); c.width = 240; c.height = 320; const x = c.getContext("2d");
    const g = x.createLinearGradient(0, 0, 120, 320); couleurs.forEach((k, i) => g.addColorStop(i / (couleurs.length - 1), k));
    x.fillStyle = g; x.fillRect(0, 0, 240, 320);
    const img = new Image(); img.onload = () => this._storeWp(img, nom); img.src = c.toDataURL("image/png");
  }
  async _pickImage(f) {
    try {
      const url = URL.createObjectURL(f), img = new Image();
      await new Promise((ok, ko) => { img.onload = ok; img.onerror = ko; img.src = url; });
      URL.revokeObjectURL(url); this._storeWp(img, f.name);
    } catch (e) { this._wmsg = "Image illisible."; this._render(); }
  }
}
const MAX_WP = 6;
const PRESETS = [["Crépuscule", ["#1F2A44", "#5B3F8C", "#E0735A"]], ["Océan", ["#0B3C5D", "#1D7A8C", "#8FD3C8"]], ["Forêt", ["#0F2A1D", "#2E6B4A", "#A8C686"]],
  ["Braise", ["#2B0F14", "#8C2F39", "#F2A65A"]], ["Nuit", ["#06080F", "#141B33", "#2A3A6B"]], ["Aube", ["#2D3561", "#C05C7E", "#F3826F"]]];
const CSS = `
.bloc{display:flex;flex-direction:column;gap:10px}
.lst{list-style:none;padding:0;margin:0;display:flex;flex-direction:column;gap:8px}
.lst>li.grow,div.grow{display:grid;gap:8px;align-items:center}
.grow>*{min-width:0}.grow input,.grow select{width:100%;flex:none;box-sizing:border-box;min-width:0}
.icob{display:flex;align-items:center;gap:6px;min-width:0;padding:4px 8px;border:1px solid var(--divider-color,#ccc);border-radius:8px;background:none;color:inherit;font:inherit;cursor:pointer;text-align:left}
.icob>span:last-child{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.icob.on{border-color:var(--primary-color)}
.icof{flex:none;display:inline-flex;background:#222;border-radius:6px;padding:3px}.icof img{width:22px;height:22px}
li.icogrille{display:flex;flex-wrap:wrap;gap:6px;padding:10px;background:#222;border-radius:10px;margin:4px 0 10px;list-style:none}
.icot{width:44px;height:44px;display:inline-flex;align-items:center;justify-content:center;border:2px solid transparent;border-radius:8px;background:#333;cursor:pointer;padding:0}
.icot img{width:30px;height:30px}.icot:hover{background:#444}.icot.on{border-color:var(--primary-color,#03a9f4)}
.icot.txt{width:auto;padding:0 10px;color:#eee;font:inherit;font-size:12px}
.icot.logo img{width:36px;height:36px;border-radius:8px}
.logos{flex-basis:100%;display:flex;flex-wrap:wrap;align-items:center;gap:6px;padding-bottom:8px;margin-bottom:4px;border-bottom:1px solid #444}
.logos .mut{color:#bbb}.logos input{background:#333;color:#eee;border:1px solid #555;border-radius:6px;padding:6px 8px;font:inherit;width:140px}
.card.wide.favtab{max-width:1100px;width:100%}
.r-favact{grid-template-columns:minmax(120px,1fr) minmax(200px,1.4fr)}
.r-fav{grid-template-columns:62px minmax(80px,1fr) minmax(100px,1fr) minmax(140px,1.4fr) max-content}
.favlogo{width:58px;height:58px;padding:0;border:1px solid var(--divider-color,#ccc);border-radius:12px;background:#222;color:#eee;cursor:pointer;display:flex;align-items:center;justify-content:center;font:inherit;font-size:11px}
.favlogo img{width:54px;height:54px;border-radius:12px}
.r-ecran{grid-template-columns:minmax(80px,1fr) minmax(100px,1fr) minmax(140px,1.4fr) minmax(90px,.9fr) max-content}
.r-etape{grid-template-columns:minmax(100px,1fr) minmax(150px,1.6fr) max-content max-content}
.r-etape>.full{grid-column:1/-1}
.kg{grid-template-columns:96px minmax(120px,1fr) minmax(120px,1fr)}
.kg>span,.att{font-size:13px;color:var(--secondary-text-color)}
.att{display:flex;align-items:center;gap:6px;white-space:nowrap}.att input{width:64px!important;flex:none}
.btns{display:flex}
.lst>li.kcard{align-items:stretch}.kcard>div.grow{width:100%}.kcard{border:1px solid var(--divider-color);border-radius:12px;padding:12px 14px;display:flex;flex-direction:column;gap:8px}
.khead{display:flex;align-items:center;gap:12px}.khead strong{flex:1;font-size:15px}
label.chk{flex-direction:row!important;flex:none!important;min-width:0!important}.chk{display:flex;align-items:center;gap:6px;font-size:13px;color:var(--secondary-text-color);cursor:pointer;white-space:nowrap}
.chk input{width:18px;height:18px;flex:none;margin:0}
.aide{font-size:13px;color:var(--secondary-text-color);margin:0}.aide summary{cursor:pointer}
@media (max-width:640px){.r-ecran,.r-etape,.r-fav,.kg{grid-template-columns:1fr 1fr}.kg>span{grid-column:1/-1}}
:host{display:block;padding:24px 32px;font-family:Inter,system-ui,sans-serif;color:var(--primary-text-color);background:var(--primary-background-color);min-height:100%;box-sizing:border-box}
header{display:flex;justify-content:space-between;align-items:center;gap:16px;flex-wrap:wrap}h1{margin:0;font-size:26px}
.right{display:flex;gap:12px;align-items:center}.warn{font-size:13px;background:#FFF7ED;color:#7A3E06;border:1px solid #F3D9AE;border-radius:99px;padding:6px 12px}
.tabs{display:flex;gap:4px;border-bottom:1px solid var(--divider-color);margin:12px 0 18px;flex-wrap:wrap}
.tabs button{background:none;border:0;border-bottom:3px solid transparent;padding:12px 16px;font:500 14px inherit;color:var(--secondary-text-color);cursor:pointer;min-height:44px}
.voyant{display:inline-flex;align-items:center;gap:6px;font-size:13px;white-space:nowrap}
.voyant .pt{width:10px;height:10px;border-radius:50%;background:#9CA3AF;flex:none}
.voyant.vert .pt{background:#16A34A}.voyant.orange .pt{background:#D97706}.voyant.rouge .pt{background:#DC2626}
.jauge{display:flex;flex-direction:column;gap:3px;min-width:110px;font-size:12px;color:var(--secondary-text-color)}
.jauge-b{display:block;height:6px;border-radius:3px;background:var(--divider-color);overflow:hidden}
.jauge-b span{display:block;height:100%;background:var(--primary-color)}
.jauge.haut .jauge-b span{background:#D97706}.jauge.plein .jauge-b span{background:#DC2626}
.tabs button.tire{opacity:.4}.tabs button.cible{background:var(--secondary-background-color,#eee)}
.tabs .on{border-color:var(--primary-color);color:var(--primary-color);font-weight:700}
button{font:inherit}.pri{background:var(--primary-color);color:#fff;border:0;border-radius:10px;height:44px;padding:0 18px;font-weight:600;cursor:pointer}
.pri:disabled{opacity:.5;cursor:not-allowed}.danger{background:none;border:1px solid var(--divider-color);border-radius:10px;height:40px;padding:0 14px;color:var(--error-color);cursor:pointer}
.split{display:flex;gap:20px;align-items:flex-start;flex-wrap:wrap}.grid{flex:1;min-width:300px;display:grid;grid-template-columns:repeat(auto-fill,minmax(200px,1fr));gap:14px}
.tile{display:flex;flex-direction:column;align-items:flex-start;gap:10px;text-align:left;background:var(--card-background-color);border:2px solid var(--divider-color);border-radius:16px;padding:18px;min-height:130px;cursor:pointer;color:inherit}
.tile.sel{border-color:var(--primary-color)}.ico{width:50px;height:50px;border-radius:13px;background:#1F2A44;color:#fff;display:flex;align-items:center;justify-content:center}.ico.alt{background:var(--secondary-background-color);color:inherit}
small,.mut{color:var(--secondary-text-color);font-size:13px}.card{background:var(--card-background-color);border:1px solid var(--divider-color);border-radius:14px;padding:20px;display:flex;flex-direction:column;gap:12px;min-width:300px;max-width:440px;box-sizing:border-box}
.card.wide{max-width:560px;flex:1}.card h3{margin:6px 0 0;font-size:12px;text-transform:uppercase;letter-spacing:.04em;color:var(--secondary-text-color)}
label{display:flex;flex-direction:column;gap:6px;font-size:12px;color:var(--secondary-text-color)}
input,select{height:42px;border:1px solid var(--divider-color);border-radius:9px;padding:0 12px;font-size:14px;background:var(--card-background-color);color:var(--primary-text-color);min-width:0}
input[type=file]{height:auto;padding:8px}.wp{border:1px solid var(--divider-color);border-radius:8px}
ol{margin:0;padding:0;list-style:none;display:flex;flex-direction:column;gap:8px}li{display:flex;gap:6px;align-items:center;flex-wrap:wrap}.stp{font-size:14px;min-width:110px}
.x{background:none;border:0;color:var(--secondary-text-color);cursor:pointer;min-width:36px;min-height:36px;font-size:16px}
.row{display:flex;justify-content:space-between;align-items:center;gap:12px;padding:8px 0;border-bottom:1px solid var(--divider-color)}.row div{display:flex;flex-direction:column;gap:4px;flex:1}
.set{background:var(--card-background-color);border:1px solid var(--divider-color);border-radius:12px;padding:14px;display:flex;flex-direction:column;gap:6px}.inl{display:flex;align-items:center;gap:4px}.inl input{flex:1}
.pl{display:flex;flex-direction:column;max-height:320px;overflow:auto;border:1px solid var(--divider-color);border-radius:9px}.pi{text-align:left;background:none;border:0;border-bottom:1px solid var(--divider-color);padding:10px 12px;min-height:44px;color:inherit;cursor:pointer}.pi:hover{background:var(--secondary-background-color)}
.igrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(56px,1fr));gap:8px;max-height:360px;overflow:auto}.ib{background:var(--secondary-background-color);border:2px solid transparent;border-radius:10px;padding:4px;cursor:pointer;min-height:52px}.ib.on{border-color:var(--primary-color)}.oi{border-radius:10px;background:#fff;padding:3px;box-sizing:border-box}.oi.dark{background:#1c2733}.pimg{position:relative;display:inline-block;line-height:0}.pb{position:absolute;right:-4px;bottom:-4px;font-size:9px;line-height:1;background:var(--primary-color);color:#fff;border-radius:6px;padding:2px 4px}.ico:has(img){background:none}.ib img{background:#fff;border-radius:8px}.dcol{flex:1;min-width:300px}.dhead{display:flex;justify-content:space-between;align-items:center;gap:12px;flex-wrap:wrap;margin-bottom:14px}.dhead h2{margin:0;font-size:18px}.dgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(270px,1fr));gap:14px}.dcard{display:flex;flex-direction:column;gap:12px;background:var(--card-background-color);border:1px solid var(--divider-color);border-radius:16px;padding:16px}.dtop{display:flex;gap:12px;align-items:center}.dn{flex:1;font-weight:700;font-size:16px;border:0;border-bottom:1px solid transparent;border-radius:0;background:transparent;height:36px;padding:0 2px}.dn:hover,.dn:focus{border-bottom-color:var(--divider-color);outline:0}.bds{display:flex;gap:6px;flex-wrap:wrap}.bd{font-size:12px;background:var(--secondary-background-color);color:var(--secondary-text-color);border-radius:99px;padding:3px 10px}.bd.live{background:#E6F4EA;color:#1E6B34}.dfoot{display:flex;justify-content:space-between;align-items:center;gap:8px}.dname{flex:1;font-weight:700;font-size:16px}.sec:disabled{opacity:.45;cursor:not-allowed}.sec{background:none;border:1px solid var(--divider-color);border-radius:10px;height:40px;padding:0 14px;color:inherit;cursor:pointer}.kc{max-width:150px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.chips{display:flex;gap:6px;flex-wrap:wrap}.chip{border:1px solid var(--divider-color);border-radius:99px;background:none;padding:0 14px;min-height:40px;color:inherit;cursor:pointer}.chip.on{background:var(--primary-color);color:#fff;border-color:transparent}.hal{max-height:400px;overflow:auto;border:1px solid var(--divider-color);border-radius:9px;padding:0 12px}.hal h4{margin:12px 0 2px;font-size:12px;text-transform:uppercase;letter-spacing:.04em;color:var(--secondary-text-color)}.hal .chk small{margin-left:auto}
.acol{flex:0 0 300px;max-width:100%;background:var(--card-background-color);border:1px solid var(--divider-color);border-radius:16px;padding:14px 12px}.acol h3{margin:2px 6px 4px}.acol .mut{margin:0 6px 10px}.alist{list-style:none;margin:0;padding:0;display:flex;flex-direction:column;gap:4px}.arow{display:flex;align-items:center;gap:10px;padding:8px 10px;border-radius:12px;border:2px solid transparent;cursor:pointer;user-select:none}.arow:hover{background:var(--secondary-background-color)}.arow.sel{border-color:var(--primary-color);background:color-mix(in srgb,var(--primary-color) 8%,transparent)}.arow .grip{cursor:grab;color:var(--secondary-text-color);font-size:18px;padding:0 2px}.arow .num{min-width:18px;text-align:right;color:var(--secondary-text-color);font-size:13px}.arow .aico{display:flex;width:36px;height:36px;align-items:center;justify-content:center;flex:none}.arow .aico>*{max-width:36px;max-height:36px}.arow .anm{display:flex;flex-direction:column;min-width:0}.arow .anm b{overflow:hidden;text-overflow:ellipsis;white-space:nowrap}.arow .anm small{color:var(--secondary-text-color)}.arow.drag{opacity:.4}.arow.over-haut{box-shadow:0 -3px 0 var(--primary-color)}.arow.over-bas{box-shadow:0 3px 0 var(--primary-color)}.aadd{margin-top:10px;width:100%}.asplit>section{flex:1;min-width:300px}@media(max-width:800px){.acol{flex:1 1 100%}}.lc{flex-basis:100%;display:flex;gap:18px;flex-wrap:wrap;padding:6px 0 10px}.lc label{flex:1;min-width:160px}.lc input[type=range]{padding:0}.lcc{flex:2;min-width:240px;display:flex;flex-direction:column;gap:8px}.sws{display:flex;gap:8px;flex-wrap:wrap}.sw{width:40px;height:40px;min-height:40px;border-radius:50%;border:2px solid var(--divider-color);padding:0;cursor:pointer;color:var(--secondary-text-color);background:var(--card-background-color)}.sw.on{outline:3px solid var(--primary-color);outline-offset:2px}.sw.oth{background:conic-gradient(red,yellow,lime,cyan,blue,magenta,red);padding:0;border-radius:50%}
.add{max-width:none}.pick{display:flex;flex-direction:column;gap:12px}.pick3{display:grid;grid-template-columns:1.1fr .9fr 1.2fr;gap:16px}@media(max-width:800px){.pick3{grid-template-columns:1fr}}
.ovl{position:fixed;inset:0;background:rgba(0,0,0,.55);display:flex;align-items:center;justify-content:center;z-index:50;padding:16px}.dlg{background:var(--card-background-color);color:var(--primary-text-color);border-radius:16px;width:min(1100px,100%);height:min(720px,100%);padding:20px;display:flex;flex-direction:column;gap:12px;box-shadow:0 12px 40px rgba(0,0,0,.4);overflow:hidden}.dhd{display:flex;justify-content:space-between;align-items:center}.dhd h2{margin:0;font-size:20px}.dlg-s{width:min(720px,100%);height:min(680px,100%)}.mbody{flex:1;overflow:auto;min-height:0}.mb{display:flex;flex-direction:column;gap:12px}
.mstep{display:flex;justify-content:space-between;align-items:center}.dots{display:flex;gap:6px}.dots span{width:9px;height:9px;border-radius:50%;background:var(--divider-color)}.dots .done{background:var(--secondary-text-color)}.dots .on{background:var(--primary-color);transform:scale(1.25)}
.devpl{max-height:none;min-height:240px}.devpl h4{margin:0;padding:8px 12px;background:var(--secondary-background-color);font-size:12px;text-transform:uppercase;letter-spacing:.04em;color:var(--secondary-text-color)}
.favs{display:flex;flex-direction:column;gap:8px}.favs li{display:flex;gap:6px;align-items:center;flex-wrap:nowrap}.favs input{flex:1}.fnum{width:72px;flex:none!important;text-align:center}.ord{min-width:22px;text-align:center;color:var(--secondary-text-color)}.favbox{display:flex;flex-direction:column;gap:10px}.favbox .inl input:first-child{flex:1}
.dlg .pick{flex:1;min-height:0}.dlg .pick3{flex:1;min-height:0}.dlg .pcol{min-height:0}.dlg .pcol .pl{flex:1;max-height:none;min-height:0}.dlg .hal{flex:1;overflow:auto;min-height:0}@media(max-width:800px){.dlg .pick3{overflow:auto;grid-template-rows:none}.dlg .pcol .pl{max-height:240px;flex:none}}
.pcol{display:flex;flex-direction:column;gap:8px;min-width:0}.ct{font-weight:700;text-transform:uppercase;letter-spacing:.04em}.pad{padding:12px}.pi.sel{background:var(--secondary-background-color);color:var(--primary-color);font-weight:700}.grow{flex:1}
.pick .pl{max-height:300px}.pi{display:flex;justify-content:space-between;align-items:center;gap:8px}.pi small{white-space:nowrap}
.az{display:flex;flex-wrap:wrap;gap:2px}.lt{min-width:28px;min-height:30px;border:0;background:none;border-radius:6px;color:var(--secondary-text-color);cursor:pointer;font-size:12px;padding:0}.lt:hover{background:var(--secondary-background-color)}.lt.on{background:var(--primary-color);color:#fff}.pick .wnav{align-items:center;margin-top:6px}
.wgrid{display:grid;grid-template-columns:repeat(auto-fill,minmax(110px,1fr));gap:14px}.wslot{display:flex;flex-direction:column;gap:6px}
.wimg{aspect-ratio:3/4;border-radius:14px;border:2px solid var(--divider-color);background:var(--secondary-background-color);padding:0;overflow:hidden;display:flex;align-items:center;justify-content:center;cursor:pointer;color:var(--secondary-text-color);font-size:28px}
.wimg img{width:100%;height:100%;object-fit:cover;display:block}.wslot.on .wimg{border-color:var(--primary-color);box-shadow:0 0 0 3px color-mix(in srgb,var(--primary-color) 30%,transparent)}.wslot.empty .wimg{border-style:dashed;cursor:default}
.wcap{display:flex;justify-content:space-between;align-items:center;min-height:28px}.pre{border:0;text-shadow:0 1px 2px #0006}
.three{display:grid;gap:10px}.err{color:var(--error-color)}
.wnav{display:flex;gap:12px;margin-top:18px}.chk{flex-direction:row;align-items:center;gap:10px;font-size:14px;color:var(--primary-text-color);min-height:44px}.chk input{height:20px;width:20px}
.pick3.pick2{grid-template-columns:1fr 1fr}@media(max-width:860px){.pick3.pick2{grid-template-columns:1fr}}
`;
const TYPES_BASE = "/harmonie_static/types/";
// pictogrammes des touches d'écran (luadraws/appscommon/asset/commands, blancs sur fond transparent)
const ICO_CMD = "/harmonie_static/commandes/";
const ARCHIVE = "https://raw.githubusercontent.com/pickysysadmin/logitech-harmony-ir-archive/main/";
const HA_DOM = { light: "Lumières", switch: "Prises", scene: "Scènes", script: "Scripts", fan: "Ventilateurs", cover: "Volets", input_boolean: "Interrupteurs virtuels", climate: "Thermostats" };
// Codes de type de Logitech. Les libellés sont déduits des modèles les plus courants de chaque code (l'archive ne les nomme pas) ;
// les codes inconnus tombent dans « Autre ».
const DEVTYPES = { ha: "Home Assistant", 1: "Téléviseur", 2: "Magnétoscope / caméscope", 25: "Magnétoscope / caméscope", 15: "TV-magnétoscope", 3: "Lecteur CD", 11: "Lecteur CD", 4: "Lecteur DVD / Blu-ray", 34: "Enregistreur DVD / Blu-ray", 47: "Enregistreur DVD / Blu-ray", 5: "Barre de son / home cinéma", 22: "Barre de son / home cinéma", 19: "Ampli / ensemble audio", 30: "Ampli / ensemble audio", 20: "Récepteur / tuner", 36: "Récepteur / tuner", 21: "Mini-chaîne / radio", 6: "Platine cassette / disque", 7: "Projecteur", 8: "Ordinateur", 10: "Ordinateur", 35: "Ordinateur", 9: "Console de jeux", 23: "Console de jeux", 12: "Décodeur TV (TNT, câble, satellite)", 14: "Décodeur TV (TNT, câble, satellite)", 16: "Décodeur TV (TNT, câble, satellite)", 18: "Décodeur TV (TNT, câble, satellite)", 13: "Moniteur / écran", 28: "Lecteur Laserdisc", 29: "Lecteur MiniDisc", 45: "Climatisation", 51: "Boîtier de streaming", 52: "Boîtier de streaming", 63: "Boîtier de streaming", 53: "Éclairage" };
if (!customElements.get("harmonie-panel")) customElements.define("harmonie-panel", HarmoniePanel);
class HarmonieCard extends HTMLElement {
  setConfig() { if (!this._p) { this._p = document.createElement("harmonie-panel"); this.append(this._p); } }
  set hass(v) { if (this._p) this._p.hass = v; }
  getCardSize() { return 12; }
}
if (!customElements.get("harmonie-card")) customElements.define("harmonie-card", HarmonieCard);
