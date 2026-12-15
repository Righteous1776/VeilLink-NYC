#!/usr/bin/env python3
"""Check exact source ordinal capture and refusal of altered retained bytes."""
import copy
import tempfile
from pathlib import Path
import unittest

from v15_urban_mesh import CellMesh
from build_v15_regional_foundations import SemanticCellMesh, merge, STEP
from reconcile_v15_foundation_authority import encode
import v15_regional_foundation_semantics as sem


class SemanticsTests(unittest.TestCase):
    def fixture(self):
        old=CellMesh(10,0,position_step=STEP)
        new=SemanticCellMesh(10,0,position_step=STEP,group_id=1)
        # Identical colour and geometry intentionally carry distinct
        # source semantics. No geometric heuristic can infer these tags.
        tri=[(641,10,1),(641,10,2),(642,10,1)]
        for cell in (old,new):
            cell.add(tri,0x777873,"pad")
            cell.add(tri,0x777873,"pad")
            cell.add([tri[0]]*3,0x777873,"pad")
            cell.add(tri,0x777873,"skirt")
            cell.add(tri,0x777873,"building")
        self.assertEqual(encode(old),encode(new))
        self.assertEqual(new.semantic_runs,[(1,"pad",0,2),(1,"skirt",2,1),(1,"building",3,1)])
        extra=SemanticCellMesh(10,0,position_step=STEP,group_id=2)
        extra.add(tri,0x777873,"building")
        extra.add(tri,0x777873,"pad")
        merge(new,extra)
        self.assertEqual(new.semantic_runs[-2:],[(2,"building",4,1),(2,"pad",5,1)])
        self.assertEqual(new.triangles,6)
        raw=encode(new)
        row=dict(x=10,z=0,file="10_0.fnd",bytes=len(raw),sha256=sem.sha(raw),
                 sourceTerrainSHA256="a"*64,groupIDs=[1,2],groundIDs=[],airIDs=[],
                 triangles=6,buildingTriangles=2,padTriangles=4)
        return new,row,raw

    def test_exact_partition(self):
        cell,row,raw=self.fixture()
        result=sem.verify_cell(row,raw,cell.semantic_runs)
        self.assertEqual(result["counts"],dict(pad=3,skirt=1,building=2))
        self.assertEqual(result["classSHA256"]["pad"],sem.sha(raw[36:132]+raw[276:324]))
        for runs in (cell.semantic_runs[:-1],list(reversed(cell.semantic_runs)),
                     [(1,"pad",0,6)],[(3,"pad",0,2)]+cell.semantic_runs[1:],
                     [(1,"pad",0,1),(1,"pad",1,1)]+cell.semantic_runs[1:]):
            with self.assertRaises(ValueError):
                sem.verify_cell(row,raw,runs)
        with self.assertRaises(ValueError):
            sem.verify_cell(row,raw[:-1],cell.semantic_runs)

    def test_retained_reproduction_and_scope(self):
        cell,row,raw=self.fixture()
        with tempfile.TemporaryDirectory() as td:
            root=Path(td)
            old=root/"old";new=root/"new"
            mass=b"abstract source mass"
            manifest=dict(schema="nyc-v15-regional-foundation-candidate.v1",
                          status="candidate-not-active",runtimeQualifiedCells=[],
                          sourceTerrainSHA256="a"*64,sourceDomainsSHA256="b"*64,
                          translatedMassingSHA256=sem.sha(mass),cells=[row],
                          summary=dict(cells=1,triangles=6),
                          groups=[dict(id=1,bounds=(640,0,704,64),members=(1,2))])
            encoded=sem.canonical(manifest)
            for directory in (old,new):
                (directory/"Cells").mkdir(parents=True)
                (directory/"Cells"/row["file"]).write_bytes(raw)
                (directory/"regional-foundations.json").write_bytes(encoded)
                (directory/"massing.bin").write_bytes(mass)
            sidecar=root/"semantics.json"
            report=sem.capture(new,manifest,{(10,0):cell},sidecar)
            proof=sem.verify_retained(old,new,sidecar,expected_pin=sem.sha(encoded))
            self.assertTrue(proof["retainedReplayVerified"])
            self.assertFalse(proof["padPrecedenceQualified"])
            self.assertFalse(proof["defaultActivation"])
            self.assertFalse(proof["releaseAccepted"])
            for field in ("defaultActivation","padPrecedenceQualified","retainedReplayVerified"):
                changed=dict(report,**{field:True})
                sidecar.write_bytes(sem.canonical(changed))
                with self.assertRaises(ValueError):
                    sem.verify_retained(old,new,sidecar,expected_pin=sem.sha(encoded))
            changed=copy.deepcopy(report)
            changed["cells"][0]["classSHA256"]["pad"]="0"*64
            sidecar.write_bytes(sem.canonical(changed))
            with self.assertRaises(ValueError):
                sem.verify_retained(old,new,sidecar,expected_pin=sem.sha(encoded))
            sidecar.write_bytes(sem.canonical(report))
            (new/"Cells"/row["file"]).write_bytes(raw[:-1]+b"x")
            with self.assertRaises(ValueError):
                sem.verify_retained(old,new,sidecar,expected_pin=sem.sha(encoded))


if __name__=="__main__":
    unittest.main(verbosity=2)
