import unittest
from make_v15_contact_free_install import safe_path,fused_estimate

class ContactFreeTests(unittest.TestCase):
    def test_paths(self):
        self.assertEqual(safe_path("V15CompactUrban/Contacts/0_0.ctp").as_posix(),"V15CompactUrban/Contacts/0_0.ctp")
        for p in ("","/tmp/x","../x","a/../b","a/./b","a//b","a\\b"):
            with self.assertRaises(ValueError):safe_path(p)
    def test_fused_adds_retained_contact(self):
        old=dict(finalBytes=100,requestBytes=300,roadDecodePeak=300,legacyLayerPeak=250,
                 nativeInstallPeak=200,flatDecodePeak=280)
        c=fused_estimate(old,dict(contactBytes=36,contactTriangles=1))
        self.assertEqual(c["requestBytes"],336)
        self.assertEqual(c["finalBytes"],100)
    def test_other_phase_not_removed(self):
        old=dict(finalBytes=100,requestBytes=500,roadDecodePeak=200,legacyLayerPeak=250,
                 nativeInstallPeak=500,flatDecodePeak=280)
        self.assertEqual(fused_estimate(old,dict(contactBytes=36,contactTriangles=1))["requestBytes"],500)
    def test_bad_receipts(self):
        old=dict(finalBytes=100,requestBytes=300,roadDecodePeak=300,legacyLayerPeak=250,
                 nativeInstallPeak=200,flatDecodePeak=280)
        with self.assertRaises(ValueError):fused_estimate(old,dict(contactBytes=37,contactTriangles=1))
        old["requestBytes"]=299
        with self.assertRaises(ValueError):fused_estimate(old,dict(contactBytes=36,contactTriangles=1))

if __name__=="__main__":unittest.main()
