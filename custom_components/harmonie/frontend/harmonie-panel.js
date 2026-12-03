// Panneau Harmony pour Home Assistant (composant web sans dépendance).
// Tout le texte saisi passe par textContent / value : jamais d'innerHTML.
const ICONS = {
  tv: "M3 5h18v12H3zM8 21h8M12 17v4",
  pad: "M3 8h18v9H3zM8 11v3M6.5 12.5h3",
  music: "M9 18V6l10-2v12M6.5 20a2.5 2.5 0 100-5 2.5 2.5 0 000 5zM16.5 18a2.5 2.5 0 100-5 2.5 2.5 0 000 5z",
  film: "M3 4h18v16H3zM7 4v16M17 4v16",
  lamp: "M9 18h6M10 21h4M12 3a6 6 0 00-4 10.5c.7.7 1 1.5 1 2.5h6c0-1 .3-1.8 1-2.5A6 6 0 0012 3z",
};
const uid = () => Math.random().toString(36).slice(2, 10);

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
  s.setAttribute("stroke-width", "1.6"); s.setAttribute("stroke-linecap", "round");
  s.setAttribute("aria-hidden", "true");
  const p = document.createElementNS("http://www.w3.org/2000/svg", "path");
  p.setAttribute("d", ICONS[name] || ICONS.tv); s.append(p); return s;
}

class HarmoniePanel extends HTMLElement {
  constructor() {
    super();
    this._tab = "activites"; this._sel = null; this._cfg = null; this._cat = {};
    this._add = { maker: "", type: "", model: "" }; this._err = "";
    this.attachShadow({ mode: "open" });
  }
  set hass(h_) { const first = !this._hass; this._hass = h_; if (first) this._load(); }
  set narrow(v) { this._narrow = v; }
  async _load() {
    try {
      this._cfg = await this._hass.callWS({ type: "harmonie/get_config" });
      const r = await fetch("/harmonie_static/catalog.json"); this._cat = r.ok ? await r.json() : {};
    } catch (e) { this._err = "Chargement impossible : " + (e.message || e); }
    this._render();
  }
  async _save() {
    try { this._cfg = await this._hass.callWS({ type: "harmonie/save_config", config: this._cfg }); this._err = ""; }
    catch (e) { this._err = "Enregistrement impossible : " + (e.message || e); }
    this._render();
  }
  _render() {
    const root = this.shadowRoot; root.replaceChildren();
    root.append(h("style", {}, CSS));
    if (!this._cfg) { root.append(h("p", { class: "mut" }, this._err || "Chargement…")); return; }
    const tabs = h("nav", { class: "tabs" }, ...[["activites", "Activités"], ["appareils", "Appareils"]].map(
      ([k, l]) => h("button", { class: this._tab === k ? "on" : "", onclick: () => { this._tab = k; this._render(); } }, l)));
    const head = h("header", {}, h("h1", {}, "Harmony"),
      h("div", { class: "right" },
        this._cfg.pending ? h("span", { class: "warn" }, "Modifications non envoyées à la télécommande") : null,
        h("button", { class: "pri", disabled: true, title: "Synchronisation radio : pas encore disponible" }, "Synchroniser")));
    root.append(head, tabs);
    if (this._err) root.append(h("p", { class: "err", role: "alert" }, this._err));
    root.append(this._tab === "activites" ? this._activities() : this._devices());
  }
  _activities() {
    const c = this._cfg, sel = c.activities.find(a => a.id === this._sel);
    const grid = h("div", { class: "grid" }, ...c.activities.map(a =>
      h("button", { class: "tile" + (a === sel ? " sel" : ""), onclick: () => { this._sel = a.id; this._render(); } },
        h("span", { class: "ico" }, icon(a.icon)), h("b", {}, a.name), h("small", {}, a.devices.length + " appareil(s)"))),
      h("button", { class: "tile", onclick: () => this._newActivity() }, h("span", { class: "ico alt" }, icon("lamp")), h("b", {}, "Ajouter une activité")));
    return h("div", { class: "split" }, grid, sel ? this._actEditor(sel) : h("p", { class: "mut" }, "Choisis une activité."));
  }
  _newActivity() {
    const a = { id: uid(), name: "Nouvelle activité", icon: "tv", devices: [] };
    this._cfg.activities.push(a); this._sel = a.id; this._save();
  }
  _actEditor(a) {
    const name = h("input", { value: a.name, "aria-label": "Nom de l'activité", maxlength: 80 });
    name.addEventListener("change", () => { a.name = name.value; this._save(); });
    const icons = h("div", { class: "icons" }, ...Object.keys(ICONS).map(k =>
      h("button", { class: "ic" + (a.icon === k ? " on" : ""), "aria-label": "Icône " + k, onclick: () => { a.icon = k; this._save(); } }, icon(k, 22))));
    const seq = h("ol", {}, ...a.devices.map((id, i) => {
      const d = this._cfg.devices.find(x => x.id === id);
      return h("li", {}, d ? d.name : id, h("button", { class: "x", "aria-label": "Retirer", onclick: () => { a.devices.splice(i, 1); this._save(); } }, "✕"));
    }));
    const pick = h("select", { "aria-label": "Ajouter un appareil à la séquence" }, h("option", { value: "" }, "Ajouter à la séquence…"),
      ...this._cfg.devices.filter(d => !a.devices.includes(d.id)).map(d => h("option", { value: d.id }, d.name)));
    pick.addEventListener("change", () => { if (pick.value) { a.devices.push(pick.value); this._save(); } });
    return h("section", { class: "card" }, h("label", {}, "Nom", name), h("h3", {}, "Icône"), icons,
      h("h3", {}, "Séquence d'allumage"), seq, pick,
      h("button", { class: "danger", onclick: () => { this._cfg.activities = this._cfg.activities.filter(x => x !== a); this._sel = null; this._save(); } }, "Supprimer l'activité"));
  }
  _devices() {
    const rows = this._cfg.devices.map(d => h("div", { class: "row" },
      h("div", {}, h("b", {}, d.name), h("small", {}, [d.maker, d.type, d.model].filter(Boolean).join(" · "))),
      h("button", { class: "danger", onclick: () => {
        this._cfg.devices = this._cfg.devices.filter(x => x !== d);
        this._cfg.activities.forEach(a => a.devices = a.devices.filter(i => i !== d.id)); this._save(); } }, "Supprimer")));
    return h("div", { class: "split" }, h("section", { class: "card" }, rows.length ? rows : h("p", { class: "mut" }, "Aucun appareil."), this._adding ? null : h("button", { class: "pri", onclick: () => { this._adding = true; this._render(); } }, "Ajouter un appareil")), this._adding ? this._addDevice() : null);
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
        this._cfg.devices.push({ id: uid(), name: a.type + " " + a.maker, maker: a.maker, type: a.type, model: a.model, ha_entity: "" });
        this._add = { maker: "", type: "", model: "" }; this._adding = false; this._save(); } }, "Ajouter"), h("button", { class: "danger", onclick: () => { this._adding = false; this._add = { maker: "", type: "", model: "" }; this._render(); } }, "Annuler"));
  }
}
const CSS = `
:host{display:block;padding:24px 32px;font-family:Inter,system-ui,sans-serif;color:var(--primary-text-color);background:var(--primary-background-color);min-height:100%;box-sizing:border-box}
header{display:flex;justify-content:space-between;align-items:center;gap:16px;flex-wrap:wrap}h1{margin:0;font-size:26px}
.right{display:flex;gap:12px;align-items:center}.warn{font-size:13px;background:#FFF7ED;color:#7A3E06;border:1px solid #F3D9AE;border-radius:99px;padding:6px 12px}
.tabs{display:flex;gap:4px;border-bottom:1px solid var(--divider-color);margin:12px 0 18px}
.tabs button{background:none;border:0;border-bottom:3px solid transparent;padding:12px 16px;font:500 14px inherit;color:var(--secondary-text-color);cursor:pointer;min-height:44px}
.tabs .on{border-color:var(--primary-color);color:var(--primary-color);font-weight:700}
button{font:inherit}.pri{background:var(--primary-color);color:#fff;border:0;border-radius:10px;height:44px;padding:0 18px;font-weight:600;cursor:pointer}
.pri:disabled{opacity:.5;cursor:not-allowed}.danger{background:none;border:1px solid var(--divider-color);border-radius:10px;height:40px;padding:0 14px;color:var(--error-color);cursor:pointer}
.split{display:flex;gap:20px;align-items:flex-start;flex-wrap:wrap}.grid{flex:1;min-width:300px;display:grid;grid-template-columns:repeat(auto-fill,minmax(180px,1fr));gap:14px}
.tile{display:flex;flex-direction:column;align-items:flex-start;gap:10px;text-align:left;background:var(--card-background-color);border:2px solid var(--divider-color);border-radius:16px;padding:18px;min-height:130px;cursor:pointer;color:inherit}
.tile.sel{border-color:var(--primary-color)}.ico{width:50px;height:50px;border-radius:13px;background:#1F2A44;color:#fff;display:flex;align-items:center;justify-content:center}.ico.alt{background:var(--secondary-background-color);color:inherit}
small,.mut{color:var(--secondary-text-color);font-size:13px}.card{background:var(--card-background-color);border:1px solid var(--divider-color);border-radius:14px;padding:20px;display:flex;flex-direction:column;gap:12px;min-width:300px;max-width:420px;box-sizing:border-box}
.card h3{margin:6px 0 0;font-size:12px;text-transform:uppercase;letter-spacing:.04em;color:var(--secondary-text-color)}
label{display:flex;flex-direction:column;gap:6px;font-size:12px;color:var(--secondary-text-color)}
input,select{height:42px;border:1px solid var(--divider-color);border-radius:9px;padding:0 12px;font-size:14px;background:var(--card-background-color);color:var(--primary-text-color)}
.icons{display:flex;gap:8px}.ic{width:44px;height:44px;border-radius:10px;border:1px solid var(--divider-color);background:var(--secondary-background-color);color:inherit;cursor:pointer}.ic.on{background:#1F2A44;color:#fff}
ol{margin:0;padding-left:20px;display:flex;flex-direction:column;gap:6px}li{font-size:14px}.x{background:none;border:0;color:var(--secondary-text-color);cursor:pointer;min-width:32px;min-height:32px}
.row{display:flex;justify-content:space-between;align-items:center;gap:12px;padding:8px 0;border-bottom:1px solid var(--divider-color)}.row div{display:flex;flex-direction:column}
.three{display:grid;gap:10px}.err{color:var(--error-color)}
`;
customElements.define("harmonie-panel", HarmoniePanel);
