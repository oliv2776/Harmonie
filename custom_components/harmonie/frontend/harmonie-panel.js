// Panneau Harmony pour Home Assistant (composant web sans dépendance).
// Tout le texte saisi passe par textContent / value : jamais d'innerHTML.
const ICONS = {
  tv: "M3 5h18v12H3zM8 21h8M12 17v4",
  pad: "M3 8h18v9H3zM8 11v3M6.5 12.5h3",
  music: "M9 18V6l10-2v12M6.5 20a2.5 2.5 0 100-5 2.5 2.5 0 000 5zM16.5 18a2.5 2.5 0 100-5 2.5 2.5 0 000 5z",
  film: "M3 4h18v16H3zM7 4v16M17 4v16",
  lamp: "M9 18h6M10 21h4M12 3a6 6 0 00-4 10.5c.7.7 1 1.5 1 2.5h6c0-1 .3-1.8 1-2.5A6 6 0 0012 3z",
};
// Types d'activité reconnus par la télécommande (Harmony Full : TypesActivite) ; le type fixe l'icône affichée.
const TYPES = { 1: "Regarder la télévision", 2: "Regarder un DVD", 3: "Jouer", 4: "Écouter de la musique", 5: "Personnalisée",
  8: "Appel vidéo", 9: "Regarder Apple TV", 10: "Regarder Roku", 11: "PC à la télévision", 12: "Smart TV",
  13: "Regarder Fire TV", 14: "Écouter Sonos", 15: "Regarder une application", 16: "Écouter des enceintes" };
const TYPE_ICON = { 1: "tv", 2: "film", 3: "pad", 4: "music", 5: "lamp", 14: "music", 16: "music" };
// Réglages de la télécommande (champs « Settings » de la configuration)
const BOOLS = { TwelveHourClock: "Horloge 12 heures", IsWiFiEnabled: "Wi-Fi", ScreenLockFlag: "Verrouillage de l'écran",
  EditLock: "Verrouillage de l'édition", HapticFlag: "Retour haptique", AccelFlag: "Capteur de mouvement",
  TimeZoneFlag: "Fuseau horaire automatique" };
const NUMS = { ScreenBrightness: "Luminosité de l'écran", KeyBrightness: "Luminosité des touches",
  ScreenTimeout: "Délai d'extinction de l'écran", HapticEffect: "Effet haptique" };
const uid = () => Math.random().toString(36).slice(2, 10);
const iconOf = a => TYPE_ICON[a.type] || "tv";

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
  c.devices.forEach(d => { d.commands = d.commands || []; });
  c.activities.forEach(a => {
    if (!a.steps) a.steps = (a.devices || []).map(id => ({ device: id, command: "Power" }));
    if (!a.type) a.type = 5;
    delete a.devices;
  });
  return c;
}

class HarmoniePanel extends HTMLElement {
  constructor() {
    super();
    this._tab = "activites"; this._sel = null; this._cfg = null; this._cat = {}; this._adding = false;
    this._add = { maker: "", type: "", model: "" }; this._err = ""; this._wmsg = "";
    this.attachShadow({ mode: "open" });
  }
  set hass(h_) { const first = !this._hass; this._hass = h_; if (first) this._load(); }
  set narrow(v) { this._narrow = v; }
  async _load() {
    try {
      this._cfg = await this._hass.callWS({ type: "harmonie/get_config" });
      const r = await fetch("/harmonie_static/catalog.json"); this._cat = r.ok ? await r.json() : {};
    } catch (e) {
      this._local = true; this._cat = CATALOG_APERCU;
      try { this._cfg = JSON.parse(localStorage.getItem("harmonie-apercu")); } catch (_) {}
      this._cfg = this._cfg || { devices: [], activities: [], pending: false };
    }
    migrate(this._cfg); this._render();
  }
  async _save() {
    if (this._local) {
      this._cfg.pending = true;
      try { localStorage.setItem("harmonie-apercu", JSON.stringify(this._cfg)); } catch (_) { this._err = "Stockage local plein : l'image est peut-être trop lourde."; }
    } else {
      try { this._cfg = migrate(await this._hass.callWS({ type: "harmonie/save_config", config: this._cfg })); this._err = ""; }
      catch (e) { this._err = "Enregistrement impossible : " + (e.message || e); }
    }
    this._render();
  }
  _render() {
    const root = this.shadowRoot; root.replaceChildren();
    root.append(h("style", {}, CSS));
    if (!this._cfg) { root.append(h("p", { class: "mut" }, this._err || "Chargement…")); return; }
    const TABS = [["activites", "Activités"], ["appareils", "Appareils"], ["boutons", "Boutons"], ["reglages", "Réglages"], ["fond", "Fond d'écran"]];
    const tabs = h("nav", { class: "tabs" }, ...TABS.map(([k, l]) =>
      h("button", { class: this._tab === k ? "on" : "", onclick: () => { this._tab = k; this._render(); } }, l)));
    const head = h("header", {}, h("h1", {}, "Harmony", this._local ? h("small", {}, "  · aperçu, données locales à ce navigateur") : null),
      h("div", { class: "right" },
        this._cfg.pending ? h("span", { class: "warn" }, "Modifications non envoyées à la télécommande") : null,
        h("button", { class: "pri", disabled: true, title: "Synchronisation radio : pas encore disponible" }, "Synchroniser")));
    root.append(head, tabs);
    if (this._err) root.append(h("p", { class: "err", role: "alert" }, this._err));
    root.append({ activites: () => this._activities(), appareils: () => this._devices(), boutons: () => this._buttons(),
      reglages: () => this._settings(), fond: () => this._wallpaper() }[this._tab]());
  }

  // ----- Activités : nom, type (donc icône), séquence d'étapes appareil + commande
  _activities() {
    if (this._wiz) return this._wizard();
    const c = this._cfg, sel = c.activities.find(a => a.id === this._sel);
    const grid = h("div", { class: "grid" }, ...c.activities.map(a =>
      h("button", { class: "tile" + (a === sel ? " sel" : ""), onclick: () => { this._sel = a.id; this._render(); } },
        h("span", { class: "ico" }, icon(iconOf(a))), h("b", {}, a.name), h("small", {}, a.steps.length + " étape(s)"))),
      h("button", { class: "tile", onclick: () => this._newActivity() }, h("span", { class: "ico alt" }, icon("lamp")), h("b", {}, "Ajouter une activité")));
    return h("div", { class: "split" }, grid, sel ? this._actEditor(sel) : h("p", { class: "mut" }, "Choisis une activité."));
  }
  _newActivity() {
    this._wiz = { step: 1, type: 0, name: "", devices: [], channel: "", volume: "", inputs: {} };
    this._render();
  }
  // Assistant de création, dans l'esprit de l'application officielle :
  // type → nom → appareils → chaînes/volume/entrées → test → fin.
  _wizard() {
    const w = this._wiz, N = 6, dev = id => this._cfg.devices.find(d => d.id === id);
    const titles = ["Type d'activité", "Nom de l'activité", "Appareils utilisés", "Chaînes, volume et entrées", "Test", "Récapitulatif"];
    let nextBtn;
    const ok = () => (w.step === 1 ? !!w.type : w.step === 2 ? !!w.name.trim() : w.step === 3 ? w.devices.length > 0 : true);
    nextBtn = h("button", { class: "pri", disabled: !ok(), onclick: () => { if (w.step === N) this._finishWizard(); else { w.step++; this._render(); } } }, w.step === N ? "Terminer" : w.step === 5 ? "Passer" : "Suivant");
    const back = h("button", { class: "danger", onclick: () => { if (w.step === 1) this._wiz = null; else w.step--; this._render(); } }, w.step === 1 ? "Annuler" : "Retour");
    let body;
    if (w.step === 1) {
      body = h("div", { class: "grid" }, ...Object.entries(TYPES).map(([k, l]) => h("button", { class: "tile" + (w.type === +k ? " sel" : ""),
        onclick: () => { w.type = +k; if (!w.name || Object.values(TYPES).includes(w.name)) w.name = l; this._render(); } },
        h("span", { class: "ico" }, icon(TYPE_ICON[k] || "tv")), h("b", {}, l))));
    } else if (w.step === 2) {
      const i = h("input", { value: w.name, "aria-label": "Nom de l'activité", maxlength: 80 });
      i.addEventListener("input", () => { w.name = i.value; nextBtn.disabled = !ok(); });
      body = h("section", { class: "card" }, h("label", {}, "Donne un nom à l'activité", i),
        h("p", { class: "mut" }, "L'icône affichée sur la télécommande dépend du type : " + TYPES[w.type] + "."));
    } else if (w.step === 3) {
      body = h("section", { class: "card" }, h("p", {}, "Sélectionne uniquement les appareils nécessaires à cette activité."),
        this._cfg.devices.length ? this._cfg.devices.map(d => {
          const c = h("input", { type: "checkbox", checked: w.devices.includes(d.id) });
          c.addEventListener("change", () => { w.devices = c.checked ? [...w.devices, d.id] : w.devices.filter(x => x !== d.id); nextBtn.disabled = !ok(); });
          return h("label", { class: "chk" }, c, d.name);
        }) : [h("p", { class: "mut" }, "Aucun appareil. Ajoutes-en d'abord dans l'onglet Appareils."),
          h("button", { class: "pri", onclick: () => { this._wiz = null; this._tab = "appareils"; this._adding = true; this._render(); } }, "Ajouter un appareil")]);
    } else if (w.step === 4) {
      const sel = (label, key) => {
        const s = h("select", { "aria-label": label }, h("option", { value: "" }, "Aucun"), ...w.devices.map(id => h("option", { value: id, selected: w[key] === id }, dev(id).name)));
        s.addEventListener("change", () => { w[key] = s.value; });
        return h("label", {}, label, s);
      };
      body = h("section", { class: "card wide" }, sel("Quel appareil change les chaînes ?", "channel"), sel("Quel appareil contrôle le volume ?", "volume"),
        h("h3", {}, "Entrée à utiliser (facultatif)"),
        ...w.devices.map(id => { const i = h("input", { value: w.inputs[id] || "", placeholder: "ex. HDMI 1", "aria-label": "Entrée de " + dev(id).name, maxlength: 40 });
          i.addEventListener("input", () => { w.inputs[id] = i.value; }); return h("label", {}, dev(id).name, i); }));
    } else if (w.step === 5) {
      body = h("section", { class: "card" }, h("p", {}, "Allume les appareils pour vérifier que tout répond, comme dans l'application officielle."),
        h("button", { class: "pri", disabled: true, title: "Le hub n'est pas encore connecté" }, "Allumer les appareils"),
        h("p", { class: "mut" }, "Test impossible pour l'instant : le hub n'envoie pas encore les ordres infrarouge. Tu peux passer cette étape."));
    } else {
      const n = id => dev(id).name;
      body = h("section", { class: "card wide" }, h("h3", {}, w.name), h("p", { class: "mut" }, TYPES[w.type]),
        h("ol", {}, ...w.devices.map(id => h("li", {}, n(id) + (w.inputs[id] ? " · entrée " + w.inputs[id] : "") +
          (w.channel === id ? " · chaînes" : "") + (w.volume === id ? " · volume" : "")))),
        h("p", { class: "mut" }, "Les modifications seront envoyées à la télécommande à la prochaine synchronisation."));
    }
    return h("div", {}, h("p", { class: "mut" }, "Nouvelle activité · étape " + w.step + " sur " + N + " · " + titles[w.step - 1]), body, h("div", { class: "wnav" }, back, nextBtn));
  }
  _finishWizard() {
    const w = this._wiz, steps = [];
    w.devices.forEach(id => { steps.push({ device: id, command: "Power" }); if ((w.inputs[id] || "").trim()) steps.push({ device: id, command: "Input " + w.inputs[id].trim() }); });
    const a = { id: uid(), name: w.name.trim(), type: w.type, steps, roles: { channel: w.channel, volume: w.volume } };
    this._cfg.activities.push(a); this._sel = a.id; this._wiz = null; this._save();
  }
  _actEditor(a) {
    const name = h("input", { value: a.name, "aria-label": "Nom de l'activité", maxlength: 80 });
    name.addEventListener("change", () => { a.name = name.value; this._save(); });
    const type = h("select", { "aria-label": "Type d'activité" }, ...Object.entries(TYPES).map(([k, l]) => h("option", { value: k, selected: +k === a.type }, l)));
    type.addEventListener("change", () => { a.type = +type.value; this._save(); });
    const steps = h("ol", {}, ...a.steps.map((s, i) => {
      const d = this._cfg.devices.find(x => x.id === s.device);
      const cmd = h("input", { value: s.command, "aria-label": "Commande", maxlength: 80, list: "cmds-" + i });
      cmd.addEventListener("change", () => { s.command = cmd.value; this._save(); });
      const dl = h("datalist", { id: "cmds-" + i }, ...(d ? d.commands : []).map(c => h("option", { value: c })));
      const mv = (dx) => { const j = i + dx; if (j < 0 || j >= a.steps.length) return; [a.steps[i], a.steps[j]] = [a.steps[j], a.steps[i]]; this._save(); };
      return h("li", {}, h("span", { class: "stp" }, d ? d.name : "(appareil supprimé)"), cmd, dl,
        h("button", { class: "x", "aria-label": "Monter", onclick: () => mv(-1) }, "↑"), h("button", { class: "x", "aria-label": "Descendre", onclick: () => mv(1) }, "↓"),
        h("button", { class: "x", "aria-label": "Retirer", onclick: () => { a.steps.splice(i, 1); this._save(); } }, "✕"));
    }));
    const pick = h("select", { "aria-label": "Ajouter une étape" }, h("option", { value: "" }, "Ajouter une étape (appareil)…"),
      ...this._cfg.devices.map(d => h("option", { value: d.id }, d.name)));
    pick.addEventListener("change", () => { if (pick.value) { a.steps.push({ device: pick.value, command: "Power" }); this._save(); } });
    return h("section", { class: "card wide" }, h("label", {}, "Nom", name), h("label", {}, "Type (fixe l'icône sur la télécommande)", type),
      h("h3", {}, "Séquence d'allumage"), steps, pick,
      h("button", { class: "danger", onclick: () => { this._cfg.activities = this._cfg.activities.filter(x => x !== a); this._sel = null; this._save(); } }, "Supprimer l'activité"));
  }

  // ----- Appareils : renommer, supprimer, ajouter (fabricant → type → modèle)
  _devices() {
    const rows = this._cfg.devices.map(d => {
      const nm = h("input", { value: d.name, "aria-label": "Nom de l'appareil", maxlength: 80 });
      nm.addEventListener("change", () => { d.name = nm.value; this._save(); });
      return h("div", { class: "row" }, h("div", {}, nm, h("small", {}, [d.maker, d.type, d.model].filter(Boolean).join(" · ") + " · " + d.commands.length + " commande(s)")),
        h("button", { class: "danger", onclick: () => {
          this._cfg.devices = this._cfg.devices.filter(x => x !== d);
          this._cfg.activities.forEach(a => a.steps = a.steps.filter(s => s.device !== d.id)); this._save(); } }, "Supprimer"));
    });
    return h("div", { class: "split" }, h("section", { class: "card wide" }, rows.length ? rows : h("p", { class: "mut" }, "Aucun appareil."),
      this._adding ? null : h("button", { class: "pri", onclick: () => { this._adding = true; this._render(); } }, "Ajouter un appareil")),
      this._adding ? this._addDevice() : null);
  }
  _addDevice() {
    const a = this._add, cat = this._cat;
    const opts = (list, cur, ph, key) => {
      const s = h("select", { "aria-label": ph }, h("option", { value: "" }, ph), ...list.map(x => h("option", { value: x, selected: x === cur }, x)));
      s.addEventListener("change", () => { a[key] = s.value; if (key === "maker") a.type = a.model = ""; if (key === "type") a.model = ""; this._render(); });
      return s;
    };
    const makers = Object.keys(cat).filter(k => !k.startsWith("_"));
    const types = a.maker ? Object.keys(cat[a.maker] || {}) : [];
    const models = a.maker && a.type ? (cat[a.maker][a.type] || []) : [];
    const ok = a.maker && a.type && a.model;
    return h("section", { class: "card" }, h("p", { class: "mut" }, "Fabricant, puis type, puis modèle. " + (cat._note || "")),
      h("div", { class: "three" }, opts(makers, a.maker, "1 · Fabricant", "maker"), opts(types, a.type, "2 · Type", "type"), opts(models, a.model, "3 · Modèle", "model")),
      h("button", { class: "pri", disabled: !ok, onclick: () => {
        this._cfg.devices.push({ id: uid(), name: a.type + " " + a.maker, maker: a.maker, type: a.type, model: a.model, ha_entity: "", commands: ["Power"] });
        this._add = { maker: "", type: "", model: "" }; this._adding = false; this._save(); } }, "Ajouter"),
      h("button", { class: "danger", onclick: () => { this._adding = false; this._add = { maker: "", type: "", model: "" }; this._render(); } }, "Annuler"));
  }

  // ----- Boutons programmables : lecture seule pour l'instant
  _buttons() {
    return h("section", { class: "card wide" }, h("h3", {}, "Boutons programmables"),
      h("p", {}, "Chaque touche physique est associée à une commande selon l'activité ou l'appareil en cours."),
      h("p", { class: "mut" }, "Pas encore modifiable : même Harmony Full ne fait que les lire. Éditer l'association demande de comprendre le format ButtonMap de la configuration ; c'est une étape à part."));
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
    return h("div", {}, h("p", { class: "mut" }, "La télécommande ne renvoie jamais ses réglages : seuls ceux que tu modifies ici seront imposés. Les plages de valeurs (luminosité, délai) ne sont pas encore vérifiées sur le matériel."), h("div", { class: "grid" }, ...items));
  }

  // ----- Fond d'écran : 240×320 + vignette 60×80, quantifié pour rester léger
  _wallpaper() {
    const w = this._cfg.wallpaper;
    const file = h("input", { type: "file", accept: "image/*", "aria-label": "Choisir une image" });
    file.addEventListener("change", () => file.files[0] && this._pickImage(file.files[0]));
    return h("section", { class: "card" }, h("h3", {}, "Fond d'écran"),
      w ? h("img", { src: "data:image/png;base64," + w.image, width: 120, height: 160, alt: "Aperçu du fond d'écran", class: "wp" }) : h("p", { class: "mut" }, "Aucun fond personnalisé."),
      w ? h("small", {}, "Image " + w.bytes + " octets" + (w.bytes > 20000 ? " : trop lourde (> 20 Ko), à éviter" : " : taille correcte")) : null,
      this._wmsg ? h("small", {}, this._wmsg) : null, file,
      w ? h("button", { class: "danger", onclick: () => { this._cfg.wallpaper = null; this._save(); } }, "Retirer le fond") : null,
      h("p", { class: "mut" }, "L'image est recadrée en 240 × 320 et réduite en couleurs (la télécommande sature au-delà de 20 Ko)."));
  }
  async _pickImage(f) {
    try {
      const url = URL.createObjectURL(f), img = new Image();
      await new Promise((ok, ko) => { img.onload = ok; img.onerror = ko; img.src = url; });
      const draw = (W, H, post) => {
        const c = document.createElement("canvas"); c.width = W; c.height = H; const x = c.getContext("2d");
        const r = Math.max(W / img.width, H / img.height), dw = img.width * r, dh = img.height * r;
        x.drawImage(img, (W - dw) / 2, (H - dh) / 2, dw, dh);
        if (post) { const d = x.getImageData(0, 0, W, H), p = d.data, q = 51; for (let i = 0; i < p.length; i += 4) { p[i] = Math.round(p[i] / q) * q; p[i + 1] = Math.round(p[i + 1] / q) * q; p[i + 2] = Math.round(p[i + 2] / q) * q; } x.putImageData(d, 0, 0); }
        return c.toDataURL("image/png").split(",")[1];
      };
      URL.revokeObjectURL(url);
      const image = draw(240, 320, true), thumb = draw(60, 80, true);
      this._cfg.wallpaper = { image, thumb, bytes: Math.floor(image.length * 3 / 4) }; this._wmsg = ""; this._save();
    } catch (e) { this._wmsg = "Image illisible."; this._render(); }
  }
}
const CSS = `
:host{display:block;padding:24px 32px;font-family:Inter,system-ui,sans-serif;color:var(--primary-text-color);background:var(--primary-background-color);min-height:100%;box-sizing:border-box}
header{display:flex;justify-content:space-between;align-items:center;gap:16px;flex-wrap:wrap}h1{margin:0;font-size:26px}
.right{display:flex;gap:12px;align-items:center}.warn{font-size:13px;background:#FFF7ED;color:#7A3E06;border:1px solid #F3D9AE;border-radius:99px;padding:6px 12px}
.tabs{display:flex;gap:4px;border-bottom:1px solid var(--divider-color);margin:12px 0 18px;flex-wrap:wrap}
.tabs button{background:none;border:0;border-bottom:3px solid transparent;padding:12px 16px;font:500 14px inherit;color:var(--secondary-text-color);cursor:pointer;min-height:44px}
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
.three{display:grid;gap:10px}.err{color:var(--error-color)}
.wnav{display:flex;gap:12px;margin-top:18px}.chk{flex-direction:row;align-items:center;gap:10px;font-size:14px;color:var(--primary-text-color);min-height:44px}.chk input{height:20px;width:20px}
`;
const CATALOG_APERCU = {
  "_note": "Exemple : à remplacer par le catalogue généré depuis les bases IR publiques.",
  "Exemple Marque A": {"Téléviseur": ["Modèle 1", "Modèle 2"], "Barre de son": ["Modèle 3"]},
  "Exemple Marque B": {"Console": ["Modèle 4"], "Lecteur": ["Modèle 5"]}
};
if (!customElements.get("harmonie-panel")) customElements.define("harmonie-panel", HarmoniePanel);
class HarmonieCard extends HTMLElement {
  setConfig() { if (!this._p) { this._p = document.createElement("harmonie-panel"); this.append(this._p); } }
  set hass(v) { if (this._p) this._p.hass = v; }
  getCardSize() { return 12; }
}
if (!customElements.get("harmonie-card")) customElements.define("harmonie-card", HarmonieCard);
