"""Exercise committed contour edits and source-density sigma through the batch viewer."""
import json
import math
import tempfile
from pathlib import Path
from unittest import TestCase

import mrcfile
import numpy as np
from playwright.sync_api import expect

from browser_tests.ruler import CalibrationViewerCase
from nice_lite.compress_volume import density_statistics_response


class DensityStatisticsTests(TestCase):
    def test_source_voxels_across_blocks_and_missing_values(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "density.mrc"
            values = np.zeros((2, 1024, 1024), dtype=np.float32)
            values[0] = -2
            values[1] = 6
            with mrcfile.new(path) as mrc:
                mrc.set_data(values)
                mrc.data[0, 0, 0], mrc.data[1, 0, 0] = np.nan, np.inf
            stats = json.loads(density_statistics_response(path).content)
            self.assertEqual(stats, {"mean": 2, "sigma": 4})
            with mrcfile.mmap(path, mode="r+") as mrc:
                mrc.data[:] = 3
            self.assertEqual(json.loads(density_statistics_response(path).content),
                             {"mean": 3, "sigma": 0})


class ContourHistoryTests(CalibrationViewerCase):
    def test_edit_gestures_bookmarks_and_redo_branch(self):
        with self.calibration_page((40, 0, 0)) as page:
            page.locator("[data-panel-target=volume3D]").click()
            number = page.locator("[data-volume-isovalue-text]")
            slider = page.locator("[data-volume-isovalue]")
            histogram = page.locator("[data-volume-histogram-level]")
            undo = page.get_by_role("button", name="Undo contour")
            redo = page.get_by_role("button", name="Redo contour")
            sigma = page.locator("[data-contour-sigma]")
            expect(number).to_be_enabled(timeout=30000)
            expect(undo).to_be_disabled()
            expect(redo).to_be_disabled()
            initial = slider.input_value()
            # Two 9^3 cubes of ones in a 96^3 zero background.
            mean = 2 * 9**3 / 96**3
            sd = math.sqrt(mean * (1 - mean))

            def check(value):
                expect(slider).to_have_value(value)
                expect(sigma).to_have_text(f"{(float(value) - mean) / sd:.2f} σ")

            def edit(value):
                number.fill(value)
                number.press("Tab")

            edit("0.3")
            page.get_by_role("button", name="Save contour").click()
            # Several live previews during a drag form one undo step when released.
            histogram.evaluate("""el => {
                for (const level of [120, 140, 153]) {
                    el.value = level;
                    el.dispatchEvent(new Event("input", {bubbles:true}));
                }
                el.dispatchEvent(new Event("change", {bubbles:true}));
            }""")
            check("0.6")
            undo.click()
            check("0.3")
            undo.click()
            check(initial)
            expect(undo).to_be_disabled()
            redo.click()
            redo.click()
            check("0.6")
            page.locator("[data-volume-bookmarks]").select_option("0.3")
            check("0.3")
            undo.click()
            check("0.6")
            slider.fill("0.75")
            check("0.75")
            expect(redo).to_be_disabled()
            undo.click()
            check("0.6")
