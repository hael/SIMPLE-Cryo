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


def exercise_comparison(page, low, high, two_states=False):
    # Observe Mol*'s actual cameras and surface transforms while driving its normal UI.
    observe = """(() => {
        const Viewer = window.molstar.Viewer, create = Viewer.create;
        window.compareViewers = [];
        Viewer.create = async function(...args) {
            const viewer = await create.apply(this, args);
            window.compareViewers.push(viewer);
            return viewer;
        };
        window.levels = () => compareViewers.map(v => v.plugin.managers.volume.hierarchy.current
            .volumes[0]?.representations[0]?.cell.transform.params.type.params.isoValue.absoluteValue);
        window.voxels = i => compareViewers[i].plugin.managers.volume.hierarchy.current
            .volumes[0]?.cell.obj.data.grid.cells.data;
        window.matches = (a,b) => a && b && a.length === b.length && a.every((v,i) => v === b[i]);
        window.poses = () => compareViewers.map(v => {
            const {position, target, up} = v.plugin.canvas3d.camera.state;
            return {position: [...position], target: [...target], up: [...up],
                    zoom: Math.hypot(...position.map((x,i) => x-target[i]))};
        });
    })();"""
    def instrument(route):
        response = route.fetch()
        route.fulfill(response=response, body=observe + response.text())

    page.route("**/molstar_volume_viewer.js*", instrument)
    page.reload()
    page.locator("[data-panel-target=volume3D]").click()
    number = page.locator("[data-volume-isovalue-text]")
    expect(number).to_be_enabled(timeout=60000)
    if two_states:
        page.evaluate("window.firstGrid = voxels(0).slice()")
        page.locator('[data-state-selector="2"]:visible').click()
        expect(number).to_be_enabled(timeout=30000)
        page.wait_for_function("voxels(0) && !matches(firstGrid, voxels(0))")
        page.evaluate("window.secondGrid = voxels(0).slice()")
        number.fill(high)
        page.get_by_role("button", name="Save contour", exact=True).click()
        page.locator('[data-state-selector="1"]:visible').click()
        expect(number).to_be_enabled(timeout=30000)
        page.wait_for_function("matches(firstGrid, voxels(0))")
    for level in [high, low]:
        number.fill(level)
        page.get_by_role("button", name="Save contour", exact=True).click()
    left = page.locator("[data-volume-bookmarks]")
    left.select_option(low)
    toggle = page.get_by_role("button", name="Compare contours")
    toggle.click()
    expect(toggle).to_have_attribute("aria-pressed", "true", timeout=60000)
    right = page.locator("[data-compare-bookmarks]")
    if two_states:
        second = page.locator('[data-volume-source] option[data-volume-state="2"]').first.get_attribute("value")
        page.locator("[data-compare-state]").select_option(second)
        expect(right).to_be_enabled(timeout=30000)
        page.wait_for_function("matches(firstGrid, voxels(0)) && matches(secondGrid, voxels(1))")
        expect(right.locator("option")).to_have_count(2)  # Placeholder and state 2's sole bookmark.
    right.select_option(high)
    page.wait_for_function("levels().length === 2 && levels().every(Number.isFinite) && levels()[0] < levels()[1]")
    lo, hi = page.evaluate("levels()")

    def gesture(pane, action):
        box = page.locator(pane + " canvas").first.bounding_box()
        x, y = box["x"] + box["width"] / 2, box["y"] + box["height"] / 2
        before = page.evaluate("poses()[0]")
        page.mouse.move(x, y)
        if action == "zoom":
            page.mouse.wheel(0, -180)
        else:
            button = "right" if action == "pan" else "left"
            page.mouse.down(button=button)
            page.mouse.move(x + 50, y + 24, steps=10)
            page.mouse.up(button=button)
        page.wait_for_function("""([old, action]) => {
            const [a,b] = poses();
            const dist = (p,q) => Math.hypot(...p.map((v,i) => v-q[i]));
            const changed = action === 'pan' ? dist(a.target,old.target) :
                action === 'zoom' ? Math.abs(a.zoom-old.zoom) : dist(a.position,old.position);
            return changed > 0.1 && ['position','target','up'].every(k => dist(a[k],b[k]) < 0.001);
        }""", arg=[before, action])

    gesture("[data-volume-molstar]", "rotate")
    gesture("[data-compare-host]", "pan")
    gesture("[data-volume-molstar]", "zoom")
    if two_states:
        page.locator("[data-compare-value]").fill(low)
    else:
        right.select_option(low)
    page.wait_for_function("v => levels().every(x => x === v)", arg=lo)
    left.select_option(high)
    page.wait_for_function("([hi,lo]) => levels()[0] === hi && levels()[1] === lo", arg=[hi, lo])
    if two_states:
        assert page.evaluate("matches(firstGrid, voxels(0)) && matches(secondGrid, voxels(1))")


class ContourComparisonTests(CalibrationViewerCase):
    def test_linked_cameras_and_independent_bookmarks(self):
        with self.calibration_page((40, 0, 0)) as page:
            exercise_comparison(page, "0.3", "0.7")


    def test_linked_cameras_and_independent_state_volumes(self):
        with self.calibration_page((40, 0, 0), second_state=(0, 40, 0)) as page:
            exercise_comparison(page, "0.3", "0.7", two_states=True)
