#!/usr/bin/env python3
"""Continuous grade bounds, original shape identity and real retained survey fit."""
import argparse
import math
from pathlib import Path
import unittest
from v15_bridge_survey_fit import (
    base_y, candidate_y, delta_at, correction_derivative, choose_blend, grade_bound,
    extremal_quadratic, plan_fit, GRADE_LIMIT,
)

class FitTests(unittest.TestCase):
    def test_cubic_boundary_continuity(self):
        self.assertEqual(delta_at(0.,20.,100.),20.)
        self.assertEqual(delta_at(100.,20.,100.),0.)
        self.assertEqual(delta_at(150.,20.,100.),0.)
        self.assertEqual(correction_derivative(0.,20.,100.),0.)
        self.assertEqual(correction_derivative(100.,20.,100.),0.)
        self.assertLess(abs(delta_at(99.999,20.,100.)),1e-6)
    def test_extremum_inside_interval(self):
        lo,hi=extremal_quadratic(0,2,-.5,0,4)
        self.assertEqual(lo[0],0)
        self.assertEqual(hi,(2.,2.))
    def test_analytic_bound_matches_dense_derivative(self):
        for rise in (-3.,0.,5.,30.):
            ramp,approach,blend=55.,360.,320.
            b=grade_bound(ramp,approach,rise,blend)
            samples=[]
            for i in range(10001):
                s=approach*i/10000
                u=s/approach
                samples.append(ramp*(.55+2.7*u*(1-u))/approach+
                               correction_derivative(s,rise,blend))
            self.assertLessEqual(max(samples),b["maximum"]+1e-9)
            self.assertGreaterEqual(min(samples),b["minimum"]-1e-9)
            # A dense grid can miss the exact fade boundary / quadratic
            # vertex. Independently evaluate those reported stations.
            for station,expected in ((b["minStation"],b["minimum"]),(b["maxStation"],b["maximum"])):
                u=station/approach
                value=ramp*(.55+2.7*u*(1-u))/approach+correction_derivative(station,rise,blend)
                self.assertAlmostEqual(value,expected,places=10)
            self.assertLessEqual(b["absoluteMaximum"]-max(map(abs,samples)),1e-5)
    def test_protected_anchor_and_grid(self):
        blend,bound=choose_blend(360.,46.,58.,31.,5.)
        self.assertEqual(blend%5,0)
        self.assertGreaterEqual(360.-blend,35.)
        self.assertGreaterEqual(bound["minimum"],0.)
        self.assertLessEqual(bound["absoluteMaximum"],.20)
    def test_impossible_fit_fails_closed(self):
        with self.assertRaises(ValueError):choose_blend(30.,40.,10.,30.,5.)
        with self.assertRaises(ValueError):choose_blend(300.,46.,58.,90.,5.)
    def test_suspended_identity_with_distinct_terminal_heights(self):
        ends=dict(start=dict(endpointRise=13.,blendMeters=100.),
                  end=dict(endpointRise=8.,blendMeters=100.))
        for s in (200.,300.,600.,900.,1000.):
            self.assertEqual(candidate_y(1200.,200.,200.,38.,ends,s),
                             base_y(1200.,200.,200.,38.,s))
        self.assertEqual(candidate_y(1200.,200.,200.,38.,ends,0.),13.)
        self.assertEqual(candidate_y(1200.,200.,200.,38.,ends,1200.),8.)
    def test_no_over_grade_return(self):
        blend,b=choose_blend(458.,40.,31.92,12.806,5.)
        self.assertLess(b["absoluteMaximum"],GRADE_LIMIT)
        self.assertGreater(blend,400)
    def test_bad_grade_interval(self):
        with self.assertRaises(ValueError): grade_bound(10,100,2,100)

def exact(root,survey):
    p=plan_fit(root,survey)
    assert p["admission"]=="held-not-shipping"
    b,v=p["bridges"]
    assert [b["segments"],v["segments"]]==[343,560]
    assert [b["changedStations"],v["changedStations"]]==[118,130]
    assert [b["unchangedStations"],v["unchangedStations"]]==[226,431]
    assert abs(b["analyticMaxGrade"]-.1505344430920813)<1e-10
    assert abs(v["analyticMaxGrade"]-.1512369789014686)<1e-10
    for bridge in p["bridges"]:
        for f in bridge["terminalFits"].values():
            s=f["groundScreen"]
            assert s["centerResidualMeters"]==0 and s["missingProbes"]==0
    assert b["terminalFits"]["start"]["groundScreen"]["beyondSurveyBlendMeters"]>390
    assert b["terminalFits"]["end"]["groundScreen"]["belowGroundMoreThan20cm"]==20
    assert v["terminalFits"]["start"]["groundScreen"]["belowGroundMoreThan20cm"]==20
    print("EXACT SURVEY FIT: 248 changed, 657 unchanged stations; continuous grade <= 15.124%; held")

if __name__=="__main__":
    parser=argparse.ArgumentParser()
    parser.add_argument("--bridge-root",type=Path)
    parser.add_argument("--survey-root",type=Path)
    a=parser.parse_args()
    if a.bridge_root or a.survey_root:
        assert a.bridge_root and a.survey_root
        exact(a.bridge_root,a.survey_root)
    unittest.main(argv=[__file__],verbosity=2)
