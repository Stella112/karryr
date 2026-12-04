"""Prints the KarryrAssetRegistry.register tuple for one deployment evidence JSON (cast tuple syntax)."""
import json
import sys

d = json.load(open(sys.argv[1]))
b, u = d["baseSepolia"], d["unichainSepolia"]
f = [d["issuer"]["address"], d["lasna"]["register"], b["stock"], u["stock"], b["payout"], u["payout"]]
sys.stdout.write('("%s",%s,0,true)' % (d.get("symbol", "kAAPL"), ",".join(f)))
