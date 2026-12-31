"""Check registration, surface samples, and the exported local-resolution legend."""
import tempfile
from pathlib import Path
from unittest import TestCase

import mrcfile
import numpy as np
from PIL import Image
from playwright.sync_api import expect

from browser_tests.ruler import CalibrationViewerCase
from nice_lite.compress_volume import local_resolution_response


class LocalResolutionFiles(TestCase):
    def test_resolution_pair_must_be_owned_and_registered(self):
        with tempfile.TemporaryDirectory() as directory:
            density = Path(directory) / "state_nu_filt.mrc"
            resolution = Path(directory) / "state_nu_locres.mrc"
            values = np.ones((12, 13, 14), dtype=np.float32)
            with mrcfile.new(density) as mrc:
                mrc.set_data(values)
                mrc.voxel_size = (1, 2, 3)
            self.assertEqual(local_resolution_response(density).status_code, 404)
            resolution.symlink_to(density)
            self.assertEqual(local_resolution_response(density).status_code, 404)
            resolution.unlink()
            with mrcfile.new(resolution) as mrc:
                mrc.set_data(values * 6)
                mrc.voxel_size = (1, 2, 3)
            response = local_resolution_response(density)
            self.assertEqual(response.status_code, 200)
            response.close()
            with mrcfile.open(resolution, mode="r+") as mrc:
                mrc.header.origin.z = 1
            self.assertEqual(local_resolution_response(density).status_code, 409)


class LocalResolutionViewerTests(CalibrationViewerCase):
    def test_surface_and_export_in_angstroms(self):
        with self.calibration_page((40, 0, 0), with_resolution=True) as page:
            def tool(name):
                return page.locator(f'[data-tool="{name}"]')
            page.locator("[data-panel-target=volume3D]").click()
            page.get_by_text("Display, measure & export", exact=True).click()
            page.locator("[data-volume-isovalue-text]").fill("0.5")
            tool("projection").select_option("Orthographic")
            tool("lighting").select_option("Flat")
            page.locator("[data-volume-axis]").select_option("+Z")
            # Observe only the legend canvas. The checks below also inspect exported pixels.
            page.evaluate("""() => {
                const proto = CanvasRenderingContext2D.prototype, original = proto.fillText;
                proto.fillText = function(text, ...args) {
                    if (this.canvas.parentElement?.hasAttribute("data-volume-viewport")) {
                        if (text === "Local resolution (Å)") window.legendText = [];
                        window.legendText?.push(text);
                    }
                    return original.call(this, text, ...args);
                };
            }""")
            tool("locres").check()
            expect(tool("locres-range")).to_be_visible()
            expect(tool("locres-low")).to_have_value("3")
            expect(tool("locres-high")).to_have_value("6")

            # Read actual downloaded pixels from the three visible faces.
            # With flat lighting, compare RGB with the reference ramp (roundoff allowed).
            blue, grey, orange = (33, 102, 172), (153, 153, 153), (230, 126, 34)

            def check_export(expected):
                with page.expect_download() as downloaded:
                    tool("png").click()
                self.assertEqual(page.evaluate("window.legendText.slice(0, 4)"),
                                 ["Local resolution (Å)", tool("locres-low").input_value(),
                                  tool("locres-high").input_value(), "No value"])
                with Image.open(downloaded.value.path()) as image:
                    pixels = np.asarray(image.convert("RGB"))
                row = pixels[pixels.shape[0] // 2]
                start, end = 80, len(row) - 80
                indices = np.flatnonzero(row[start:end].min(axis=1) < 215) + start
                bands = np.split(indices, np.flatnonzero(np.diff(indices) > 1) + 1)
                bands = [band for band in bands if len(band) >= 6]
                self.assertEqual(len(bands), 3)
                for band, color in zip(bands, expected):
                    np.testing.assert_allclose(row[band[len(band)//2]], color, atol=5)
                # Legend samples near the low and high ends of the horizontal ramp.
                np.testing.assert_allclose(pixels[33, 15], blue, atol=5)
                np.testing.assert_allclose(pixels[33, 172], orange, atol=5)
                np.testing.assert_allclose(pixels[65, 18], grey, atol=1)

            check_export([blue, grey, orange])
            page.locator("[data-volume-axis]").select_option("−Z")
            page.locator("[data-volume-isovalue-text]").fill("0.65")
            expect(tool("locres-low")).to_have_value("3")
            expect(tool("locres-high")).to_have_value("6")
            check_export([orange, grey, blue])
            tool("locres-high").fill("9")
            tool("locres-high").press("Tab")
            check_export([(131, 114, 103), grey, blue])
            tool("locres").uncheck()
            expect(tool("locres-range")).to_be_hidden()
