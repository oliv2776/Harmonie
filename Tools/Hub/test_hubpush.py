"""Test de bout en bout de la poussee HA -> hub : le plan de custom_components/harmonie/hubpush.py est
rejoue par le vrai code C++ du hub (esphome/tests/resources_cli.cpp --plan), puis la reponse radio
a une requete `get` est decodee et comparee a la ressource d'origine.
Lancer : python3 -I Tools/Hub/test_hubpush.py"""
import asyncio, importlib.util, json, os, subprocess, sys, tempfile, zlib

RACINE = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import test_resources as tr  # noqa: E402  (decodeur de trames partage)

spec = importlib.util.spec_from_file_location("hubpush", os.path.join(RACINE, "custom_components", "harmonie", "hubpush.py"))
hp = importlib.util.module_from_spec(spec); spec.loader.exec_module(hp)


def ligne(action, d):
    if action == "ressource_debut":
        return "debut %(nom)s %(etag)s %(hetag)s %(max_age)d %(def_len)d %(raw_len)d %(adler)d" % d
    if action == "ressource_morceau":
        return "morceau %(nom)s %(offset)d %(donnees)s" % d
    if action == "ressource_fin":
        return "fin %(nom)s" % d
    return "efface"


def main():
    res = [{"uri": "harmony://Account/9/DeviceList", "etag": "11111111-aaaa", "resource": {"d": [{"i": i, "n": "N%d" % i} for i in range(400)]}},
           {"uri": "harmony://Remote/3/Settings?x=1", "etag": "22222222-bbbb", "resource": {"s": "é" * 300}},
           {"uri": "https://x/HomeAutomationService/Config", "etag": "33333333-cccc", "resource": {"ha": True}}]
    assert [hp.nom_ressource(r["uri"]) for r in res] == ["DeviceList", "Settings", "AutomationConfig"]
    plan = hp.plan(res)
    assert plan[0][0] == "ressources_effacer" and all(len(d.get("donnees", "")) <= 640 for _, d in plan)
    # la fonction asynchrone appelle bien chaque action dans l'ordre
    vus = []
    async def appeler(a, d): vus.append((a, d))
    assert asyncio.run(hp.pousser(res, appeler)) == len(plan) and vus == plan
    with tempfile.TemporaryDirectory() as tmp:
        fp = os.path.join(tmp, "plan.txt"); open(fp, "w").write("\n".join(ligne(a, d) for a, d in plan) + "\n")
        exe = os.path.join(tmp, "cli")
        subprocess.run(["g++", "-std=c++11", "-O1", "-o", exe, os.path.join(RACINE, "esphome", "tests", "resources_cli.cpp")], check=True)
        for r in res:
            fq = os.path.join(tmp, "q.json")
            open(fq, "w").write(json.dumps({"id": 7, "uri": "proxy.resource?get", "params": {"uri": r["uri"]}}))
            out = subprocess.run([exe, "--plan", fp, fq], capture_output=True, text=True).stdout.split("\n")
            nom = hp.nom_ressource(r["uri"])
            rep = tr.decoder([l for l in out[1:] if l])[3]
            assert rep["data"]["etag"] == r["etag"], r["uri"]
            if nom == "DeviceList":
                # contenu livre par hot.1.data.resource, pas dans la reponse au get
                assert out[0] == "ACTION getEntete" and rep["data"]["resource"] == {}, out[0]
                open(fq, "w").write(json.dumps(tr.fichier(nom)))
                out = subprocess.run([exe, "--plan", fp, fq], capture_output=True, text=True).stdout.split("\n")
                assert out[0] == "ACTION fichier", out[0]
                contenu = tr.decoder_fichier([l for l in out[1:] if l])[1]
                assert json.loads(contenu) == r["resource"], r["uri"]
            else:
                assert out[0] == "ACTION get", out[0]
                assert rep["data"]["resource"] == r["resource"], r["uri"]
        # un morceau altere est refuse par le hub (pas de ressource a moitie servie)
        mauvais = [l for l in open(fp).read().split("\n") if l]
        k = next(i for i, l in enumerate(mauvais) if l.startswith("morceau"))
        del mauvais[k]
        open(fp, "w").write("\n".join(mauvais) + "\n")
        out = subprocess.run([exe, "--plan", fp, fq], capture_output=True, text=True).stdout
        assert out.startswith("REFUS"), out
    print("poussee HA -> hub : %d appels pour %d ressources, relue par le code du hub" % (len(plan), len(res)))
    print("OK")


if __name__ == "__main__":
    main()
