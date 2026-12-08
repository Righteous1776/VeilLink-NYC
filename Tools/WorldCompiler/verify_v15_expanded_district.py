"""Independently validate enlarged district and parent reuse receipts."""
import argparse
from pathlib import Path
import json

from v15_urban_sources import read_json,sha
from verify_v15_urban_pilot import run as verify_urban,read_cell
from expand_v15_urban_district import verify_subset

def require(ok,label):
    if not ok:
        raise ValueError(label)

def run(previous,expanded,audit):
    old=read_json(previous/"Urban"/"urban.json")
    new=read_json(expanded/"Urban"/"urban.json")
    receipt=new["expansion"]
    require(receipt["parentUrbanSHA256"]==sha((previous/"Urban"/"urban.json").read_bytes()),"parent urban digest")
    require(receipt["oldRadius"]==2 and receipt["newRadius"]==4,"expansion policy")
    verify_subset(previous,expanded)
    previous_rows={(r["x"],r["z"]):r for r in old["cells"]}
    current_rows={(r["x"],r["z"]):r for r in new["cells"]}
    require(set(current_rows)=={(x,z) for x in range(-4,5) for z in range(-4,5)},"expanded cell map")
    seen=set()
    for key in ("reused","rebuilt","fresh"):
        for r in receipt[key]:
            coord=(r["x"],r["z"])
            require(coord not in seen and coord in current_rows,"expansion receipt ID")
            seen.add(coord)
            current=current_rows[coord]
            require(current["sha256"]==r["sha256"],"expanded cell receipt")
            if key=="fresh":
                require(coord not in previous_rows,"fresh cell existed")
            else:
                require(coord in previous_rows,"parent cell missing")
                parent=previous_rows[coord]
                require(set(parent["groupIDs"]).issubset(current["groupIDs"]),"expanded cell loses group")
                if key=="reused":
                    require(current==parent,"reused row mutation")
                    require((previous/"Urban"/parent["file"]).read_bytes()==(expanded/"Urban"/current["file"]).read_bytes(),"reused cell mutation")
                else:
                    require(r["previousSHA256"]==parent["sha256"],"rebuild parent digest")
                    require(set(parent["groupIDs"])!=set(current["groupIDs"]),"unneeded rebuild")
    require(seen==set(current_rows) and len(receipt["fresh"])==56 and len(receipt["reused"])+len(receipt["rebuilt"])==25,"expansion partition")
    require(new["districtGroups"]>=old["districtGroups"] and new["districtComponents"]>=old["districtComponents"],"expanded building loss")
    verify_urban(expanded,audit)
    print(json.dumps(dict(result="PASS",cells=len(seen),reused=len(receipt["reused"]),rebuilt=len(receipt["rebuilt"]),fresh=len(receipt["fresh"]))))

if __name__=="__main__":
    p=argparse.ArgumentParser()
    for name in ("previous","expanded","audit"):
        p.add_argument(name,type=Path)
    a=p.parse_args()
    run(a.previous,a.expanded,a.audit)
