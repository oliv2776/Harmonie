"""Panneau Harmony : configuration de la télécommande (activités, appareils) dans Home Assistant.

Version 0.1 : stockage et interface uniquement. La synchronisation radio vers le
hub n'est pas encore branchée (voir Documentation/HA/ARCHITECTURE-CONFIG.md).
"""
from __future__ import annotations

from pathlib import Path

import voluptuous as vol

from homeassistant.components import frontend, panel_custom, websocket_api
from homeassistant.components.http import StaticPathConfig
from homeassistant.config_entries import ConfigEntry
from homeassistant.core import HomeAssistant, callback
from homeassistant.helpers.storage import Store

from .const import (DOMAIN, MAX_ACTIVITIES, MAX_DEVICES, MAX_TEXT, STORAGE_KEY,
                    STORAGE_VERSION, URL_BASE)

EMPTY = {"devices": [], "activities": [], "pending": False}


def _txt(v) -> str:
    return v.strip()[:MAX_TEXT] if isinstance(v, str) else ""


def _clean(cfg: dict) -> dict:
    """Ne garde que les champs connus, bornés : la configuration vient du navigateur."""
    devices = []
    for d in (cfg.get("devices") or [])[:MAX_DEVICES]:
        if isinstance(d, dict) and _txt(d.get("id")) and _txt(d.get("name")):
            devices.append({k: _txt(d.get(k)) for k in
                            ("id", "name", "maker", "type", "model", "ha_entity")})
    ids = {d["id"] for d in devices}
    acts = []
    for a in (cfg.get("activities") or [])[:MAX_ACTIVITIES]:
        if isinstance(a, dict) and _txt(a.get("id")) and _txt(a.get("name")):
            seq = [_txt(x) for x in (a.get("devices") or [])[:20] if _txt(x) in ids]
            acts.append({"id": _txt(a["id"]), "name": _txt(a["name"]),
                         "icon": _txt(a.get("icon")) or "tv", "devices": seq})
    return {"devices": devices, "activities": acts, "pending": True}


async def async_setup_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    store = Store(hass, STORAGE_VERSION, STORAGE_KEY)
    state = {"store": store, "data": await store.async_load() or dict(EMPTY)}
    hass.data[DOMAIN] = state

    await hass.http.async_register_static_paths(
        [StaticPathConfig(URL_BASE, str(Path(__file__).parent / "frontend"), False)])
    await panel_custom.async_register_panel(
        hass, webcomponent_name="harmonie-panel", frontend_url_path="harmonie",
        module_url=f"{URL_BASE}/harmonie-panel.js", sidebar_title="Harmony",
        sidebar_icon="mdi:remote", require_admin=True)

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/get_config"})
    @callback
    def ws_get(hass, connection, msg):
        connection.send_result(msg["id"], hass.data[DOMAIN]["data"])

    @websocket_api.require_admin
    @websocket_api.websocket_command({vol.Required("type"): "harmonie/save_config",
                                      vol.Required("config"): dict})
    @websocket_api.async_response
    async def ws_save(hass, connection, msg):
        data = _clean(msg["config"])
        hass.data[DOMAIN]["data"] = data
        await hass.data[DOMAIN]["store"].async_save(data)
        connection.send_result(msg["id"], data)

    websocket_api.async_register_command(hass, ws_get)
    websocket_api.async_register_command(hass, ws_save)
    return True


async def async_unload_entry(hass: HomeAssistant, entry: ConfigEntry) -> bool:
    frontend.async_remove_panel(hass, "harmonie")
    hass.data.pop(DOMAIN, None)
    return True
