import itertools
import unittest
import numpy as np

from v15_smooth_surface import Surface
from v15_adaptive_smooth_mesh import (
    build_tile, edge_rates, pattern, LATTICE, CELL_TRIANGLE_LIMIT
)
from recover_v15_source_bounded_terrain import (
    check_seams, decode, encode, limit_vertices, measure,
    recovered_topology, seam_signature, topology_certificate, triangle_domains,
)

class SourceBoundedTerrain(unittest.TestCase):
    def make_surface(self, width=65, height=65):
        # Deliberate surveyed ridge and steep change crossing a chunk edge.
        nodes = {(x, z): 100 + 4*x + 3*z + (210 if 63 <= x <= 64 and 28 <= z <= 32 else 0)
                 for x in range(width) for z in range(height)}
        return Surface.from_nodes(nodes)

    def test_source_triangle_containment_all_transition_patterns(self):
        levels = (1, 2, 4, 8, 16, 32)
        for n in levels:
            for rates in itertools.product([a for a in levels if a >= n], repeat=4):
                p = pattern(n, *rates).astype(np.float64) / LATTICE
                diagonal = p[:, :, 0] - p[:, :, 1]
                self.assertTrue(np.all((diagonal >= 0).all(axis=1) |
                                       (diagonal <= 0).all(axis=1)), (n, rates))

    def test_diagonal_crossing_denied(self):
        uv = np.array([[.25,.75],[.75,.25],[.75,.75]], dtype=float)
        with self.assertRaisesRegex(ValueError, "diagonal"):
            triangle_domains(uv, np.array([[0,1,2]]))

    def test_metre_crossing_denied(self):
        uv = np.array([[.9,.2],[1.1,.2],[1,.8]], dtype=float)
        with self.assertRaisesRegex(ValueError, "metre"):
            triangle_domains(uv, np.array([[0,1,2]]))

    def test_recovered_ridge_and_measured_nodes(self):
        s = self.make_surface()
        l = np.full((64,64),2,dtype=np.uint8)
        mesh, n = build_tile(s,l,edge_rates(l),0,0)
        self.assertIsNotNone(mesh)
        v,t = mesh
        q = limit_vertices(s,0,0,v)
        m = measure(s,0,0,q,t)
        self.assertLessEqual(m["continuousSourceDisplacementBound"],.12)
        self.assertEqual(m["measuredNodes"],4225)
        self.assertGreater(np.count_nonzero(v[:,1]!=q[:,1]),0)
        self.assertEqual(len(t),n)
        # Source maximum is exact on the emitted triangles, not merely a
        # quarter-metre grid of sample points.
        for weights in ((.01,.02,.97),(.7,.11,.19),(.25,.5,.25)):
            points=np.asarray(weights) @ q[t].astype(np.float64)
            d=np.abs(points[:,1]-s.linear(points[:,0],points[:,2]))
            self.assertLessEqual(float(d.max()),m["continuousSourceDisplacementBound"]+1e-8)

    def test_boundary_topology_preserved_between_held_and_approved(self):
        s=self.make_surface(129,65)
        # Synthetic two-cell extent placed at cells 0 and 1. Topology
        # routine expects a symmetric domain; create a 3x3 level grid
        # and use its center row for the two actual source cells.
        levels=np.ones((192,192),dtype=np.uint8)
        levels[64:128,64:128]=8
        levels[90:99,127:129]=32
        chosen,edges=recovered_topology(levels,{(0,0)},1,2)
        old=edge_rates(levels)
        np.testing.assert_array_equal(edges[64:128,127,1],old[64:128,127,1])
        np.testing.assert_array_equal(edges[64:128,128,0],old[64:128,128,0])
        self.assertEqual(int(chosen[64:128,64:128].max()),2)
        a,_=build_tile(s,chosen[64:128,64:],edges[64:128,64:],0,0)
        b,_=build_tile(s,levels[64:128,64:],old[64:128,64:],1,0)
        self.assertIsNotNone(a);self.assertIsNotNone(b)
        av=limit_vertices(s,0,0,a[0])
        bv=limit_vertices(s,1,0,b[0])
        self.assertEqual(check_seams({(0,0):seam_signature(av,a[1]),
                                      (1,0):seam_signature(bv,b[1])}),1)
        # A single changed shared height cannot be silently admitted.
        wrong=bv.copy()
        i=np.flatnonzero((wrong[:,0]==0)&(wrong[:,2]==30))[0]
        wrong[i,1]+=.01
        with self.assertRaisesRegex(ValueError,"seam height"):
            check_seams({(0,0):seam_signature(av,a[1]),
                         (1,0):seam_signature(wrong,b[1])})

    def test_dense_held_interior_returns_to_native_budget(self):
        s=self.make_surface()
        original=np.full((64,64),8,dtype=np.uint8)
        mesh,n=build_tile(s,original,edge_rates(original),0,0)
        self.assertIsNone(mesh)
        self.assertGreater(n,CELL_TRIANGLE_LIMIT)
        chosen,edges=recovered_topology(original,{(0,0)},0,4)
        mesh,n=build_tile(s,chosen,edges,0,0)
        # 4 subdivisions everywhere still leaves 131072 baseline faces;
        # boundary transition fans add faces, so this case must remain held
        # unless a lower level is explicitly selected.
        self.assertIsNone(mesh)
        chosen,edges=recovered_topology(original,{(0,0)},0,2)
        mesh,n=build_tile(s,chosen,edges,0,0)
        self.assertIsNotNone(mesh)
        self.assertLess(n,CELL_TRIANGLE_LIMIT)

    def test_unchanged_plane_is_byte_exact(self):
        s=Surface.from_nodes({(x,z): 100+2*x+3*z for x in range(65) for z in range(65)})
        l=np.ones((64,64),dtype=np.uint8)
        mesh,_=build_tile(s,l,edge_rates(l),0,0)
        v,t=mesh
        q=limit_vertices(s,0,0,v)
        self.assertEqual(encode(0,0,v,t),encode(0,0,q,t))
        raw=encode(0,0,q,t)
        v2,t2=decode(raw,0,0)
        np.testing.assert_array_equal(v,v2)
        np.testing.assert_array_equal(t,t2)
        with self.assertRaises(ValueError):decode(raw[:-1],0,0)
        with self.assertRaises(ValueError):decode(raw,1,0)

    def test_missing_triangle_rejected(self):
        s=self.make_surface()
        l=np.ones((64,64),dtype=np.uint8)
        mesh,_=build_tile(s,l,edge_rates(l),0,0)
        v,t=mesh
        with self.assertRaisesRegex(ValueError,"area"):
            topology_certificate(v,t[:-1])

if __name__=="__main__":
    unittest.main()
