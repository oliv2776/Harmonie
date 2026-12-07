"""Ancien nom du composant du Hub Harmonie : il s'appelle maintenant harmonie_hub.

Ce composant ne fait qu'expliquer la migration : un YAML qui charge encore harmony_hub
obtient ce message à la compilation au lieu d'une erreur « composant introuvable ».
"""
import esphome.config_validation as cv

MIGRATION = (
    "Le composant harmony_hub s'appelle maintenant harmonie_hub. Dans le YAML du hub : "
    "1) external_components -> components: [harmonie_hub] ; "
    "2) renommer la section « harmony_hub: » en « harmonie_hub: » ; "
    "3) esphome -> name: harmonie-hub, et pour CE SEUL flash ajouter sous wifi: "
    "« use_address: harmony-hub.local » (ou l'adresse IP du hub), à retirer ensuite. "
    "Modèle complet : esphome/harmonie-hub.yaml du dépôt."
)


def _renomme(_config):
    raise cv.Invalid(MIGRATION)


CONFIG_SCHEMA = _renomme
