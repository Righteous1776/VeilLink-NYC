import unittest
from build_v15_primary_foundation_delta import candidate_reason

class DeltaTests(unittest.TestCase):
    def test_admitted(self):
        self.assertIsNone(candidate_reason(dict(status="level-group-candidate"),True,True))
    def test_boundary(self):
        self.assertEqual(candidate_reason(dict(status="level-group-candidate"),False,True),"outside-expanded-survey")
    def test_no_reconstruction(self):
        self.assertEqual(candidate_reason(dict(status="level-group-candidate"),True,False),"accepted-group-reconstruction-missing")
    def test_preserve_review(self):
        for status in ("protected-structure-review","known-width-road-overlap-review","terrace-basement-review"):
            self.assertEqual(candidate_reason(dict(status=status),True,False),status)
if __name__=="__main__":unittest.main()
