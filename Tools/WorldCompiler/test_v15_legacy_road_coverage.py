import unittest
from shapely.geometry import Polygon, box
from build_v15_legacy_road_coverage import classify_strip, ordered_rows, verify_cell_ancestry


class LegacyRoadCoverageTests(unittest.TestCase):
    def setUp(self):
        self.domain = box(0, 0, 128, 128)
        self.coverage = {(0, 0): box(0, 0, 64, 64),
                         (1, 0): box(64, 0, 128, 64)}

    def classify(self, footprint, members, coverage=None):
        return classify_strip(footprint, members,
                              self.coverage if coverage is None else coverage,
                              self.domain)

    def test_full_single_cell(self):
        result = self.classify(box(8, 8, 32, 12), {(0, 0)})
        self.assertEqual(result["status"], "horizontal-replacement-candidate")
        self.assertEqual(result["uncoveredArea"], 0)

    def test_exact_shared_seam(self):
        result = self.classify(box(60, 8, 70, 12), {(0, 0), (1, 0)})
        self.assertEqual(result["status"], "horizontal-replacement-candidate")
        self.assertEqual(result["coveredArea"], 40)
        self.assertEqual(result["members"], [[0, 0], [1, 0]])

    def test_gap_not_replaced(self):
        coverage = {(0, 0): box(0, 0, 63.9, 64), (1, 0): self.coverage[(1, 0)]}
        result = self.classify(box(60, 8, 70, 12), {(0, 0), (1, 0)}, coverage)
        self.assertEqual(result["status"], "coverage-gap")
        self.assertGreater(result["uncoveredArea"], 0)

    def test_missing_neighbor_preserves_whole_strip(self):
        result = self.classify(box(60, 8, 70, 12), {(0, 0), (1, 0)},
                               {(0, 0): self.coverage[(0, 0)]})
        self.assertEqual(result["status"], "boundary-review")

    def test_domain_boundary(self):
        self.assertEqual(self.classify(box(124, 8, 132, 12), {(1, 0), (2, 0)})["status"],
                         "boundary-review")
        self.assertEqual(self.classify(box(0, 8, 2, 12), {(0, 0)})["status"],
                         "boundary-review")
        self.assertIsNone(self.classify(box(150, 8, 160, 12), {(2, 0)}))

    def test_rotated_footprint(self):
        shape = Polygon([(61, 8), (67, 10), (65, 16), (59, 14)])
        result = self.classify(shape, {(0, 0), (1, 0)})
        self.assertEqual(result["status"], "horizontal-replacement-candidate")

    def test_rotated_footprint_with_real_sliver(self):
        shape = Polygon([(61, 8), (67, 10), (65, 16), (59, 14)])
        coverage = {(0, 0): box(0, 0, 63.99999, 64),
                    (1, 0): self.coverage[(1, 0)]}
        result = self.classify(shape, {(0, 0), (1, 0)}, coverage)
        self.assertEqual(result["status"], "coverage-gap")
        self.assertGreater(result["uncoveredArea"], 0)

    def test_outside_cell_coverage_cannot_fill_neighbor_gap(self):
        coverage = {(0, 0): box(0, 0, 128, 64),
                    (1, 0): box(65, 0, 128, 64)}
        result = self.classify(box(60, 8, 70, 12), {(0, 0), (1, 0)}, coverage)
        self.assertEqual(result["status"], "coverage-gap")
        self.assertAlmostEqual(result["uncoveredArea"], 4)

    def test_coverage_hole(self):
        road = box(0, 0, 64, 64).difference(box(10, 10, 11, 11))
        result = self.classify(box(8, 8, 12, 12), {(0, 0)}, {(0, 0): road})
        self.assertEqual(result["status"], "coverage-gap")
        self.assertEqual(result["uncoveredArea"], 1)

    def test_distinct_prior_and_final_road_ancestry(self):
        source = dict(sha256="static", offset=48, count=2)
        receipt = dict(legacyStaticSHA256="static", legacyStaticOffset=48,
                       legacyStaticTriangles=2, sourceRoadSHA256="final",
                       sourceContactSHA256="contact", terrainSHA256="terrain")
        prior = dict(geometrySHA256="prior")
        final = dict(status="admitted", sourceRoadGeometrySHA256="prior",
                     roadGeometrySHA256="final", contactSHA256="contact",
                     terrainSHA256="terrain")
        verify_cell_ancestry(source, receipt, prior, final)
        for key in ("sourceRoadGeometrySHA256", "roadGeometrySHA256",
                    "contactSHA256", "terrainSHA256"):
            with self.subTest(key=key):
                with self.assertRaises(ValueError):
                    verify_cell_ancestry(source, receipt, prior, dict(final, **{key:"bad"}))

    def test_final_foundation_gap_is_not_source_coverage(self):
        shape = box(8, 8, 16, 12)
        source = self.classify(shape, {(0,0)})
        final = self.classify(shape, {(0,0)},
                              {(0,0): self.coverage[(0,0)].difference(box(9,9,10,10))})
        self.assertEqual(source["status"], "horizontal-replacement-candidate")
        self.assertEqual(final["status"], "coverage-gap")
        self.assertEqual(final["uncoveredArea"], 1)

    def test_receipt_cell_extent(self):
        rows = [dict(x=x, z=z) for x in range(-4, 5) for z in range(-4, 5)]
        self.assertEqual(len(ordered_rows(rows)), 81)
        with self.assertRaises(ValueError):
            ordered_rows(rows[:-1] + [rows[0]])


if __name__ == "__main__":
    unittest.main()
