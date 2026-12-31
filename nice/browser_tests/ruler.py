"""Exercise the production NICE batch viewer against temporary, calibrated MRC maps.

In the NICE Python environment install playwright and run playwright install chromium.
From nice/ run python manage.py test browser_tests.ruler --settings=nice_project.settings_local.
NICE_CHROMIUM can point to an existing Chromium executable. The job page loads its
pinned Mol* assets from the same CDN as an interactive session.
"""
from contextlib import contextmanager
import io
import math
import os
import tempfile
import time
from itertools import groupby
from pathlib import Path

import mrcfile
import numpy as np
from PIL import Image
from django.conf import settings
from django.contrib.auth import get_user_model
from django.contrib.staticfiles.testing import StaticLiveServerTestCase
from django.utils.timezone import now
from playwright.sync_api import expect, sync_playwright

from nice_lite.models import JobModel, ProjectModel, WorkspaceModel


def landmark_centers(canvas, horizontal):
    """Locate the two gray faces in screenshots, independent of the viewer's picking math."""
    deadline = time.monotonic() + 15
    previous = None
    while time.monotonic() < deadline:
        screenshot = canvas.screenshot(style="[data-volume-viewport] > canvas { visibility: hidden !important; }")
        rgb = np.asarray(Image.open(io.BytesIO(screenshot)).convert("RGB"))
        height, width = rgb.shape[:2]
        # Exclude the toolbars on the edges. The fixture has an otherwise white background.
        y, x = np.where(rgb.max(axis=2) < 225)
        keep = (x > 70) & (x < width - 70) & (y > 28) & (y < height - 45)
        x, y = x[keep], y[keep]
        # Two halves of one visible face are not two landmarks. Require two
        # disjoint silhouette bands along the expected screen axis.
        along = x if horizontal else y
        occupied = np.flatnonzero(np.bincount(along) >= 6)
        bands = []
        for _, group in groupby(enumerate(occupied), key=lambda item: item[1] - item[0]):
            band = [value for _, value in group]
            if len(band) >= 6:
                bands.append((band[0], band[-1]))
        if len(bands) != 2 or bands[1][0] - bands[0][1] < 6:
            previous = None
            continue
        centers = []
        for low, high in bands:
            part = (along >= low) & (along <= high)
            centers.append((round(x[part].mean()), round(y[part].mean())))
        if centers == previous:
            return centers
        previous = centers
    raise AssertionError("Two stationary calibration faces did not appear in the viewport")


# Observe the actual annotation draw. The sidebar alone could retain a stale distance.
OBSERVE_DRAW = """
const proto = CanvasRenderingContext2D.prototype;
const arc = proto.arc, fillText = proto.fillText, clearRect = proto.clearRect;
function onOverlay(ctx) {
    return ctx.canvas.parentElement?.hasAttribute('data-volume-viewport');
}
proto.clearRect = function(...args) {
    if (onOverlay(this)) {
        window.lastRulerDraw = null;
        this.rulerPoints = [];
        window.drawnRulerLines = 0;
    }
    return clearRect.apply(this, args);
};
const stroke = proto.stroke;
proto.stroke = function(...args) {
    if (onOverlay(this) && this.strokeStyle === "#f39a36") window.drawnRulerLines++;
    return stroke.apply(this, args);
};
proto.arc = function(x, y, ...args) {
    if (onOverlay(this)) (this.rulerPoints ??= []).push([x, y]);
    return arc.call(this, x, y, ...args);
};
proto.fillText = function(text, ...args) {
    if (onOverlay(this) && this.rulerPoints?.length === 2 && /^\\d+\\.\\d{2} Å$/.test(text)) {
        window.lastRulerDraw = { text, points: [...this.rulerPoints] };
    }
    return fillText.call(this, text, ...args);
};
"""


class CalibrationViewerCase(StaticLiveServerTestCase):
    def calibration_state(self, job_dir, state, offset, with_resolution=False):
        path = job_dir / f"rec_final_state{state:02d}.mrc"
        data = np.zeros((96, 96, 96), dtype=np.float32)
        for sign in (-1, 1):
            x, y, z = (48 + sign * delta // 2 for delta in offset)
            data[z-4:z+5, y-4:y+5, x-4:x+5] = 1
        if with_resolution:
            data[44:53, 44:53, 44:53] = 1
            resolution = np.zeros_like(data)
            resolution[:, :, :40] = 3
            resolution[:, :, 56:] = 6
            with mrcfile.new(job_dir / "rec_final_state01_nu_locres.mrc") as mrc:
                mrc.set_data(resolution)
                mrc.voxel_size = (2.0, 1.5, 1.0)
        with mrcfile.new(path) as mrc:
            mrc.set_data(data)
            mrc.voxel_size = (2.0, 1.5, 1.0)
            mrc.update_header_stats()
        return dict(state=state, box=96, smpd=2.0, volpath=str(path), volpath_min=0, volpath_max=1)

    def calibration_job(self, workspace, number, offset, with_resolution=False, second_state=None):
        job_dir = Path(workspace.proj.dirc) / workspace.dirc / f"{number}_solve3D"
        job_dir.mkdir(parents=True)
        states = [self.calibration_state(job_dir, 1, offset, with_resolution)]
        if second_state is not None:
            states.append(self.calibration_state(job_dir, 2, second_state))
        return JobModel.objects.create(
            name="Ruler calibration", dset=workspace, disp=number, dirc=job_dir.name,
            prog="solve3D", pckg="simple", status="finished", cdat=now(),
            master_stats={"project_metadata": {"cls3D": {"final": states}}},
        )

    @contextmanager
    def calibration_page(self, offset, with_resolution=False, other_offset=None, second_state=None):
        with tempfile.TemporaryDirectory() as directory:
            project = ProjectModel.objects.create(name="Calibration", dirc=directory, date=now())
            user = get_user_model().objects.create_user(username="ruler-test")
            workspace = WorkspaceModel.objects.create(
                name="Calibration", proj=project, user=user.username, dirc="workspace"
            )
            job = self.calibration_job(workspace, 1, offset, with_resolution, second_state)
            if other_offset is not None:
                other = self.calibration_job(workspace, 2, other_offset)
                self.other_job_url = f"{self.live_server_url}/viewbatch/{other.pk}?volume_viewer=1"
            self.client.force_login(user)
            cookie = self.client.cookies[settings.SESSION_COOKIE_NAME].value
            with sync_playwright() as driver:
                browser = driver.chromium.launch(
                    executable_path=os.environ.get("NICE_CHROMIUM"),
                    args=["--use-angle=swiftshader", "--enable-unsafe-swiftshader"],
                )
                try:
                    context = browser.new_context(viewport={"width": 1500, "height": 1050})
                    context.add_cookies([dict(name=settings.SESSION_COOKIE_NAME, value=cookie,
                                              url=self.live_server_url)])
                    context.add_init_script(OBSERVE_DRAW)
                    page = context.new_page()
                    page.goto(f"{self.live_server_url}/viewbatch/{job.pk}?volume_viewer=1")
                    yield page
                finally:
                    browser.close()



class VolumeRulerTests(CalibrationViewerCase):
    def check_ruler(self, offset, expected, view, rotated_view, horizontal=False):
        with self.calibration_page(offset) as page:
            self.measure(page, expected, view, rotated_view, horizontal)

    def measure(self, page, expected, view, rotated_view, horizontal):
        page.locator("[data-panel-target=volume3D]").click()
        expect(page.locator("[data-volume-inspection]")).to_be_enabled(timeout=30000)
        page.get_by_text("Display, measure & export", exact=True).click()
        self.measure_open_map(page, expected, view, rotated_view, horizontal)

    def measure_open_map(self, page, expected, view, rotated_view, horizontal):
        page.locator("[data-volume-isovalue-text]").fill("0.5")
        page.locator("[data-tool=projection]").select_option("Orthographic")
        page.locator("[data-volume-axis]").select_option(view)
        page.locator("[data-tool=measure]").check()
        canvas = page.locator("[data-volume-molstar] canvas").first
        centers = landmark_centers(canvas, horizontal)
        box = canvas.bounding_box()
        for x, y in centers:
            page.mouse.click(box["x"] + x, box["y"] + y)
        output = page.locator("[data-tool=distances]")
        expect(output).to_contain_text("Å")
        label = output.inner_text()
        # A sub-voxel allowance for picking the nearest screen pixel at this viewport size.
        self.assertAlmostEqual(float(label.split()[0]), expected, delta=0.5)
        before = page.evaluate("window.lastRulerDraw")
        self.assertEqual(before["text"], label)
        page.locator("[data-tool=measure]").uncheck()
        # Use a camera preset to exercise a repeatable rotation on software GPU runners.
        page.locator("[data-volume-axis]").select_option(rotated_view)
        page.wait_for_function("""old => window.lastRulerDraw?.points.every(
            ([x,y], i) => Math.hypot(x-old[i][0], y-old[i][1]) > 3)""", arg=before["points"])
        self.assertEqual(page.evaluate("window.lastRulerDraw.text"), label)
        expect(output).to_have_text(label)

    def test_x(self):
        self.check_ruler((40, 0, 0), 80, "+Z", "−Z", horizontal=True)

    def test_y(self):
        self.check_ruler((0, 40, 0), 60, "+Z", "+Y")

    def test_z(self):
        self.check_ruler((0, 0, 40), 40, "+Y", "+X")

    def test_xyz_diagonal(self):
        self.check_ruler((24, 24, 32), math.sqrt(48**2 + 36**2 + 32**2), "+Z", "+X")

    def add_two_rulers(self, page, horizontal):
        page.locator("[data-volume-isovalue-text]").fill("0.5")
        page.locator("[data-tool=projection]").select_option("Orthographic")
        page.locator("[data-volume-axis]").select_option("+Z")
        page.locator("[data-tool=measure]").check()
        canvas = page.locator("[data-volume-molstar] canvas").first
        rows = page.locator("[data-tool=measurement-rows] tr")
        for index in (0, 1):
            points = landmark_centers(canvas, horizontal)
            box = canvas.bounding_box()
            # Shift the second endpoint slightly for a distinguishable second ruler.
            for j, (x, y) in enumerate(points):
                shift = 6 * index * j
                page.mouse.click(box["x"] + x - (shift if horizontal else 0),
                                 box["y"] + y - (0 if horizontal else shift))
            expect(rows).to_have_count(index + 1)
        return rows.all_inner_texts()

    def test_measurement_rows_copy_and_delete(self):
        with self.calibration_page((40, 0, 0)) as page:
            page.context.grant_permissions(["clipboard-read", "clipboard-write"], origin=self.live_server_url)
            page.locator("[data-panel-target=volume3D]").click()
            expect(page.locator("[data-volume-inspection]")).to_be_enabled(timeout=30000)
            page.get_by_text("Display, measure & export", exact=True).click()
            self.add_two_rulers(page, horizontal=True)
            rows = page.locator("[data-tool=measurement-rows] tr")
            saved_row = rows.nth(1).inner_text()
            saved_distance = rows.nth(1).locator("[data-tool=distances]").inner_text()
            self.assertNotEqual(rows.first.locator("[data-tool=distances]").inner_text(), saved_distance)
            for index in (0, 1):
                row = rows.nth(index)
                cells = row.locator("td")
                length = float(cells.nth(0).inner_text().split()[0])
                start, end = [[float(v) for v in cells.nth(j).inner_text().split(", ")] for j in (1, 2)]
                self.assertAlmostEqual(length, math.dist(start, end), delta=0.025)
                if index == 0:
                    # Known centers of the +Z faces on a (2, 1.5, 1) Å grid.
                    np.testing.assert_allclose(start, [56, 72, 52.5], atol=0.6)
                    np.testing.assert_allclose(end, [136, 72, 52.5], atol=0.6)
                row.get_by_role("button", name=f"Copy measurement {index + 1}").click()
                expect(page.locator("[data-tool=status]")).to_have_text(f"Copied measurement {index + 1}.")
                header, data = page.evaluate("navigator.clipboard.readText()").splitlines()
                self.assertEqual(header.split("\t"), ["Distance (Å)", "Start X (Å)", "Start Y (Å)",
                                                     "Start Z (Å)", "End X (Å)", "End Y (Å)", "End Z (Å)"])
                self.assertEqual([float(v) for v in data.split("\t")], [length, *start, *end])
            page.get_by_role("button", name="Delete measurement 1").click()
            expect(rows).to_have_count(1)
            self.assertEqual(rows.first.inner_text(), saved_row)
            page.wait_for_function("label => window.lastRulerDraw?.text === label", arg=saved_distance)
            page.reload()
            page.locator("[data-panel-target=volume3D]").click()
            expect(page.locator("[data-volume-inspection]")).to_be_enabled(timeout=30000)
            page.get_by_text("Display, measure & export", exact=True).click()
            expect(rows).to_have_count(1)
            self.assertEqual(rows.first.inner_text(), saved_row)
            page.wait_for_function("label => window.lastRulerDraw?.text === label", arg=saved_distance)
            page.get_by_role("button", name="Delete measurement 2").click()
            expect(rows).to_have_count(0)
            expect(page.get_by_role("table", name="Surface measurements")).to_be_hidden()

    def test_saved_rulers_are_isolated_and_deletion_survives_reopen(self):
        with self.calibration_page((40, 0, 0), other_offset=(0, 40, 0)) as page:
            first_url = page.url
            other_url = self.other_job_url
            rows = page.locator("[data-tool=measurement-rows] tr")

            def reopen(url, expected_rows):
                page.goto(url)
                page.locator("[data-panel-target=volume3D]").click()
                expect(page.locator("[data-volume-inspection]")).to_be_enabled(timeout=30000)
                page.get_by_text("Display, measure & export", exact=True).click()
                expect(rows).to_have_count(len(expected_rows))
                self.assertEqual(rows.all_inner_texts(), expected_rows)
                page.wait_for_function("n => window.drawnRulerLines === n", arg=len(expected_rows))
                if expected_rows:
                    label = rows.first.locator("[data-tool=distances]").inner_text()
                    page.wait_for_function("t => window.lastRulerDraw?.text === t", arg=label)

            self.measure(page, 80, "+Z", "−Z", horizontal=True)
            first_row = rows.first.inner_text()
            reopen(other_url, [])
            page.goto(other_url)
            self.measure(page, 60, "+Z", "+Y", horizontal=False)
            other_row = rows.first.inner_text()
            reopen(first_url, [first_row])
            page.get_by_role("button", name="Delete measurement 1", exact=True).click()
            expect(rows).to_have_count(0)
            reopen(other_url, [other_row])
            reopen(first_url, [])

    def switch_to(self, tab, state, expected_rows):
        rows = tab.locator("[data-tool=measurement-rows] tr")
        tab.locator(f'[data-state-selector="{state}"]:visible').click()
        selected = tab.locator("[data-volume-source] option:checked")
        expect(selected).to_have_attribute("data-volume-state", str(state))
        expect(tab.locator("[data-volume-inspection]")).to_be_enabled(timeout=30000)
        expect(rows).to_have_count(len(expected_rows))
        self.assertEqual(rows.all_inner_texts(), expected_rows)
        tab.wait_for_function("n => window.drawnRulerLines === n", arg=len(expected_rows))
        if expected_rows:
            label = rows.first.locator("[data-tool=distances]").inner_text()
            tab.wait_for_function("t => window.lastRulerDraw?.text === t", arg=label)

    def reopen_job(self, page):
        context, job_url = page.context, page.url
        page.close()
        reopened = context.new_page()
        reopened.goto(job_url)
        reopened.locator("[data-panel-target=volume3D]").click()
        expect(reopened.locator("[data-volume-inspection]")).to_be_enabled(timeout=30000)
        reopened.get_by_text("Display, measure & export", exact=True).click()
        return reopened

    def test_saved_rulers_follow_state_switches_within_one_job(self):
        with self.calibration_page((40, 0, 0), second_state=(0, 40, 0)) as page:
            rows = page.locator("[data-tool=measurement-rows] tr")

            self.measure(page, 80, "+Z", "−Z", horizontal=True)
            first_row = rows.first.inner_text()
            self.switch_to(page, 2, [])
            self.measure_open_map(page, 60, "+Z", "+Y", horizontal=False)
            second_row = rows.first.inner_text()
            self.switch_to(page, 1, [first_row])
            self.switch_to(page, 2, [second_row])
            page.get_by_role("button", name="Delete measurement 1", exact=True).click()
            expect(rows).to_have_count(0)
            self.switch_to(page, 1, [first_row])
            self.switch_to(page, 2, [])

            reopened = self.reopen_job(page)
            self.switch_to(reopened, 1, [first_row])
            self.switch_to(reopened, 2, [])
            self.switch_to(reopened, 1, [first_row])

    def test_clear_measurements_only_clears_selected_state_after_reopen(self):
        with self.calibration_page((40, 0, 0), second_state=(0, 40, 0)) as page:
            page.locator("[data-panel-target=volume3D]").click()
            expect(page.locator("[data-volume-inspection]")).to_be_enabled(timeout=30000)
            page.get_by_text("Display, measure & export", exact=True).click()
            first_rows = self.add_two_rulers(page, horizontal=True)
            self.switch_to(page, 2, [])
            second_rows = self.add_two_rulers(page, horizontal=False)
            self.switch_to(page, 1, first_rows)
            self.switch_to(page, 2, second_rows)
            page.get_by_role("button", name="Clear measurements", exact=True).click()
            expect(page.locator("[data-tool=measurement-rows] tr")).to_have_count(0)
            page.wait_for_function("window.drawnRulerLines === 0")
            reopened = self.reopen_job(page)
            self.switch_to(reopened, 1, first_rows)
            self.switch_to(reopened, 2, [])
            self.switch_to(reopened, 1, first_rows)
