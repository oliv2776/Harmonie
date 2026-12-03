import json, os, sys, tempfile
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import types_index as T


def test_aller_retour():
    assert T.decoder(T.ecarts([5, 1, 9])) == [1, 5, 9]
    assert T.initiale("3B_Technology") == "3" and T.initiale("--") == "_"


def test_construire():
    with tempfile.TemporaryDirectory() as tmp:
        src, out = os.path.join(tmp, "a"), os.path.join(tmp, "o")
        os.makedirs(src + "/devices/Sony")
        json.dump([{"c": 3, "n": "Sony", "s": "Sony"}], open(src + "/index.json", "w"))
        modeles = [{"f": "a.json", "m": "A"}, {"f": "b.json", "m": "B"}, {"f": "c.json", "m": "C"}]
        json.dump(modeles, open(src + "/devices/Sony/index.json", "w"))
        for f, t in (("a", 1), ("b", 4), ("c", 1)):
            json.dump({"deviceType": t}, open(src + "/devices/Sony/%s.json" % f, "w"))
        T.construire(src, out)
        d = json.load(open(out + "/s.json"))["Sony"]
        assert d["n"] == 3
        assert T.decoder(d["t"]["1"]) == [0, 2] and T.decoder(d["t"]["4"]) == [1]


if __name__ == "__main__":
    test_aller_retour(); test_construire(); print("OK")
