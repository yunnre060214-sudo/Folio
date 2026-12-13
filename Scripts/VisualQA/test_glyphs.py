"""Verify intrinsic template sizes before Xcode compiles the optical vectors."""
from pathlib import Path
import json
import re
import unittest
import xml.etree.ElementTree as XML

ROOT = Path(__file__).resolve().parents[2]
CATALOG = ROOT / 'Folio/Assets.xcassets/FolioSymbols'
SVG = '{http://www.w3.org/2000/svg}'


class GlyphSourceTests(unittest.TestCase):
    def test_optical_sizes_are_native_points_and_use_no_external_resources(self):
        glyphs = set()
        for folder in sorted(CATALOG.glob('*.imageset')):
            with self.subTest(asset=folder.stem):
                match = re.fullmatch(r'FolioSymbol-([a-z]+)-(light|regular)-(\d+)', folder.stem)
                self.assertIsNotNone(match)
                name, weight, size = match.groups()
                self.assertNotIn((name, weight, size), glyphs)
                glyphs.add((name, weight, size))
                source = folder / (folder.stem + '.svg')
                metadata = json.loads((folder / 'Contents.json').read_text())
                self.assertEqual(metadata['images'], [{'filename': source.name, 'idiom': 'universal'}])
                self.assertTrue(metadata['properties']['preserves-vector-representation'])
                self.assertEqual(metadata['properties']['template-rendering-intent'], 'template')
                svg = XML.fromstring(source.read_text(encoding='utf-8'))
                self.assertEqual(svg.tag, SVG + 'svg')
                self.assertEqual(svg.attrib, {'width': size, 'height': size, 'viewBox': f'0 0 {size} {size}'})
                self.assertEqual(len(svg), 1)
                outline = svg[0]
                self.assertEqual(outline.tag, SVG + 'path')
                self.assertEqual(len(outline), 0)
                self.assertEqual(outline.attrib.keys(), {'d', 'fill', 'fill-rule'})
                self.assertEqual(outline.get('fill'), '#000000')
                self.assertTrue(re.fullmatch(r'[MLQCZ. \d]+', outline.get('d')))
                points = [float(v) for v in re.findall(r'\d+(?:\.\d+)?', outline.get('d'))]
                self.assertGreater(len(points), 4)
                self.assertTrue(all(0 <= p <= int(size) for p in points))
        self.assertEqual(len(glyphs), 61)
        self.assertEqual(len({name for name, _, _ in glyphs}), 35)
