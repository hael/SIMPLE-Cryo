const DEFAULT_SURFACE_COLOR = 0x808080;
const DEFAULT_VISIBLE_VOXEL_FRACTION = 0.01;
const STARTING_ZOOM_FACTOR = 2;

function selectedVolumeOption(sourceSelect) {
    return sourceSelect.options[sourceSelect.selectedIndex] || null;
}

function datasetNumber(option, name) {
    const value = Number(option?.dataset[name]);
    return Number.isFinite(value) ? value : null;
}

function volumeDensityRange(option) {
    const minimum = datasetNumber(option, "volumeMinimum");
    const maximum = datasetNumber(option, "volumeMaximum");
    return minimum !== null && maximum !== null && maximum > minimum
        ? {minimum, maximum}
        : null;
}

function densityToInt8(option, value) {
    const range = volumeDensityRange(option);
    // Match the server's linear conversion while keeping controls in source units.
    return range
        ? Math.max(-128, Math.min(127,
            -128 + 255 * (value - range.minimum) / (range.maximum - range.minimum)))
        : value;
}

function int8ToDensity(option, value) {
    const range = volumeDensityRange(option);
    return range
        ? range.minimum + (value + 128) * (range.maximum - range.minimum) / 255
        : value;
}

function voxelHistogram(values) {
    // The volume endpoint sends signed 8-bit voxels, so a histogram avoids
    // sorting or copying the full grid in the browser.
    if (!(values instanceof Int8Array) || !values.length) {
        throw new Error("The loaded volume has no 8-bit voxel data.");
    }
    const counts = new Uint32Array(256);
    for (const value of values) {
        counts[value + 128] += 1;
    }

    return counts;
}

function topOnePercentThreshold(counts, voxelCount) {
    let remaining = Math.max(1, Math.ceil(voxelCount * DEFAULT_VISIBLE_VOXEL_FRACTION));
    for (let value = 127; value >= -128; value--) {
        remaining -= counts[value + 128];
        if (remaining <= 0) {
            return value;
        }
    }
}

function contourBookmarkPrefix(panel, option) {
    return "simple:contour:v1:" + JSON.stringify([panel.dataset.bookmarkUser, option.value]) + ":";
}

function savedContours(prefix, min, max) {
    return Object.keys(localStorage)
        .filter(key => key.startsWith(prefix))
        .map(key => key.slice(prefix.length))
        .filter(v => v !== "" && Number.isFinite(Number(v)) && Number(v) >= min && Number(v) <= max)
        .map(Number).sort((a, b) => a - b);
}

function initializeInspection(root, viewer, input, source) {
    const panel = root.querySelector("[data-volume-inspection]");
    const canvas = panel.querySelector("canvas");
    const context = canvas.getContext("2d");
    const level = panel.querySelector("[data-volume-histogram-level]");
    const bookmarks = panel.querySelector("[data-volume-bookmarks]");
    const axis = panel.querySelector("[data-volume-axis]");
    const clip = panel.querySelector("[data-volume-clip]");
    const storageNotice = panel.querySelector("[data-volume-bookmark-notice]");
    const undo = panel.querySelector("[data-contour-undo]");
    const redo = panel.querySelector("[data-contour-redo]");
    const sigma = panel.querySelector("[data-contour-sigma]");
    const history = [];
    let cursor = -1;
    let statistics = null;
    let statisticsRequest;
    let bookmarkPrefix;

    function syncHistory() {
        const preview = cursor >= 0 && Number(input.value) !== history[cursor];
        undo.disabled = cursor < 1 && !preview;
        redo.disabled = preview || cursor + 1 >= history.length;
    }

    function commit() {
        const value = Number(input.value);
        if (cursor >= 0 && value !== history[cursor]) {
            history.splice(cursor + 1);
            history.push(value);
            cursor = history.length - 1;
        }
        syncHistory();
    }

    function syncSigma() {
        sigma.textContent = statistics
            ? ((Number(input.value) - statistics.mean) / statistics.sigma).toFixed(2) + " σ"
            : "σ unavailable";
    }

    async function loadStatistics(option) {
        if (!volumeDensityRange(option)) return;
        const url = new URL(option.value, location.href);
        url.searchParams.set("statistics", "density");
        const controller = new AbortController();
        statisticsRequest = controller;
        try {
            const response = await fetch(url, {signal: controller.signal});
            if (!response.ok) return;
            const result = await response.json();
            if (!controller.signal.aborted && Number.isFinite(result.mean)
                && Number.isFinite(result.sigma) && result.sigma > 0) {
                statistics = result;
                syncSigma();
            }
        } catch (error) {
            if (!controller.signal.aborted) console.warn("Contour statistics unavailable.", error);
        }
    }
    const bars = document.createElement("canvas");
    bars.width = canvas.width;
    bars.height = canvas.height;

    function sync() {
        const value = Number(input.value);
        const index = densityToInt8(selectedVolumeOption(source), value) + 128;
        syncHistory();
        syncSigma();
        level.value = String(Math.round(index));
        level.setAttribute("aria-valuetext", formatDensity(value));
        context.clearRect(0, 0, canvas.width, canvas.height);
        context.drawImage(bars, 0, 0);
        context.fillStyle = "#ffc857";
        context.fillRect(Math.round(index * (canvas.width - 2) / 255), 0, 2, canvas.height);
        bookmarks.value = Array.from(bookmarks.options).some(o => o.value === input.value)
            ? input.value : "";
    }

    function choose(value) {
        input.value = String(value);
        input.dispatchEvent(new Event("input", {bubbles: true}));
    }

    // Input previews are continuous; native change events mark a completed gesture.
    level.addEventListener("change", commit);
    input.addEventListener("change", commit);
    undo.addEventListener("click", () => {
        if (Number(input.value) === history[cursor]) cursor--;
        choose(history[cursor]);
    });
    redo.addEventListener("click", () => choose(history[++cursor]));

    level.addEventListener("input", () => choose(
        int8ToDensity(selectedVolumeOption(source), Number(level.value) - 128)
    ));
    level.addEventListener("focus", () => { canvas.style.outline = "2px solid currentColor"; });
    level.addEventListener("blur", () => { canvas.style.outline = ""; });
    panel.querySelector("[data-volume-bookmark]").addEventListener("click", () => {
        const value = String(Number(input.value));
        if (!Array.from(bookmarks.options).some(option => option.value === value)) {
            bookmarks.add(new Option(formatDensity(Number(value)), value));
        }
        bookmarks.value = value;
        try {
            // Independent keys let simultaneous tabs save different levels safely.
            localStorage.setItem(bookmarkPrefix + value, "1");
            storageNotice.textContent = "";
        } catch {
            storageNotice.textContent = "Browser storage unavailable. Saved for this visit.";
        }
    });
    bookmarks.addEventListener("change", () => {
        if (bookmarks.value !== "") {
            choose(bookmarks.value);
            commit();
        }
    });
    axis.addEventListener("change", () => {
        if (!axis.value) return;
        const camera = viewer.plugin.canvas3d.camera;
        const {target, position} = camera.state;
        const distance = Math.hypot(...position.map((v, i) => v - target[i]));
        const dimension = "XYZ".indexOf(axis.value[1]);
        const next = [...target];
        next[dimension] += (axis.value[0] === "+" ? 1 : -1) * distance;
        camera.setState({position: next, up: dimension === 1 ? [0, 0, 1] : [0, 1, 0]}, 0);
        axis.value = "";
    });
    clip.addEventListener("input", () => {
        viewer.plugin.canvas3d.setProps({cameraClipping: {far: false, radius: Number(clip.value)}});
    });

    return {
        sync,
        commit,
        clear() {
            statisticsRequest?.abort();
            statistics = null;
            history.length = 0;
            cursor = -1;
            syncSigma();
            syncHistory();
            panel.disabled = true;
            bookmarks.length = 1;
            bookmarks.value = "";
            clip.value = "0";
            context.clearRect(0, 0, canvas.width, canvas.height);
        },
        load(counts, option) {
            // The source URL includes the job's map identity and its file version.
            bookmarkPrefix = contourBookmarkPrefix(panel, option);
            storageNotice.textContent = "";
            try {
                const values = savedContours(bookmarkPrefix, Number(input.min), Number(input.max));
                for (const value of values) {
                    bookmarks.add(new Option(formatDensity(value), String(value)));
                }
            } catch {
                storageNotice.textContent = "Browser storage unavailable. Bookmarks last for this visit.";
            }
            const plot = bars.getContext("2d");
            plot.clearRect(0, 0, bars.width, bars.height);
            plot.fillStyle = "#81c9ce";
            const maximum = Math.log1p(Math.max(...counts));
            counts.forEach((count, bin) => {
                const height = Math.log1p(count) / maximum * bars.height;
                plot.fillRect(bin * 2, bars.height - height, 2, height);
            });
            history.push(Number(input.value));
            cursor = 0;
            loadStatistics(option);
            panel.disabled = false;
            sync();
        },
    };
}

function formatDensity(value) {
    return Number(value.toPrecision(5)).toString();
}

function configureIsovalueControl(option, input, text, value) {
    const range = volumeDensityRange(option);
    for (const control of [input, text]) {
        control.min = String(range?.minimum ?? -128);
        control.max = String(range?.maximum ?? 127);
        control.step = "any";
    }
    input.value = String(value);
    text.value = formatDensity(value);
}

async function updateMolstarIsovalue(viewer, absoluteValue) {
    const representation = viewer.plugin.managers.volume.hierarchy.current
        .volumes[0]?.representations[0]?.cell;
    const transform = representation?.transform;
    if (!transform?.params || transform.params.type?.name !== "isosurface") {
        return false;
    }

    await viewer.plugin.build().to(transform.ref).update({
        ...transform.params,
        type: {
            ...transform.params.type,
            params: {
                ...transform.params.type.params,
                isoValue: {kind: "absolute", absoluteValue},
            },
        },
    }).commit();
    return true;
}

async function addMolstarSurface(viewer, volume, absoluteValue, colorValue = DEFAULT_SURFACE_COLOR, alpha = 1) {
    const {registry, themes} = viewer.plugin.representation.volume;
    const isosurface = registry.get("isosurface");
    const color = themes.colorThemeRegistry.get("uniform");
    const size = themes.sizeThemeRegistry.get("uniform");
    await viewer.plugin.build().to(volume.cell).apply(
        window.molstar.lib.plugin.StateTransforms.Representation.VolumeRepresentation3D,
        {
            type: {name: "isosurface", params: {
                ...isosurface.defaultValues,
                gpuDataType: "float",
                alpha,
                isoValue: {kind: "absolute", absoluteValue},
            }},
            colorTheme: {name: "uniform", params: {
                ...color.defaultValues,
                value: colorValue,
            }},
            sizeTheme: {name: "uniform", params: size.defaultValues},
        },
    ).commit();
}

function formatVolumeMetadata(option) {
    const dimensions = ["volumeWidth", "volumeHeight", "volumeDepth"]
        .map((name) => datasetNumber(option, name));
    const voxelSize = ["volumeVoxelX", "volumeVoxelY", "volumeVoxelZ"]
        .map((name) => datasetNumber(option, name));
    const details = [];
    if (dimensions.every((value) => value !== null)) {
        details.push(`${dimensions.join(" × ")} voxels`);
    }
    if (voxelSize.every((value) => value !== null)) {
        details.push(`${voxelSize.map((value) => value.toPrecision(4)).join(" × ")} Å/voxel`);
    }
    return details.join(" · ");
}

function startingCameraSnapshot(scene, camera) {
    const {center, radius} = scene.boundingSphereVisible;
    const snapshot = camera.getFocus(center, radius);
    const {position, target} = snapshot;
    if (!position || !target) {
        return snapshot;
    }
    return {
        ...snapshot,
        clipFar: false,
        up: [0, 1, 0],
        position: [target[0], target[1], target[2] + Math.hypot(...position.map((v, i) => v - target[i])) / STARTING_ZOOM_FACTOR],
    };
}

function shiftVolumeGrid(grid) {
    grid.cells = {...grid.cells, data: Uint8Array.from(grid.cells.data, (value) => value + 128)};
    grid.stats = {
        ...grid.stats,
        min: grid.stats.min + 128,
        max: grid.stats.max + 128,
        mean: grid.stats.mean + 128,
    };
}

async function createVolumeViewer(element) {
    const viewer = await window.molstar.Viewer.create(element, {
        layoutIsExpanded: false,
        layoutShowControls: false,
        layoutShowRemoteState: false,
        layoutShowSequence: false,
        layoutShowLog: false,
        layoutShowLeftPanel: false,
        viewportShowExpand: false,
        viewportShowSelectionMode: false,
        viewportShowAnimation: false,
        viewportShowTrajectoryControls: false,
        viewportBackgroundColor: "#ffffff",
    });

    viewer.plugin.canvas3d?.setProps({
        camera: {manualReset: true},
        trackball: {
            minDistance: 0.01,
            autoAdjustMinMaxDistance: {
                name: "on",
                params: {
                    minDistanceFactor: 0,
                    minDistancePadding: 0.1,
                    maxDistanceFactor: 10,
                    maxDistanceMin: 20,
                },
            },
        },
    });

    return viewer;
}

function initializeContourComparison(root, left, source, leftValue) {
    const find = name => root.querySelector("[data-compare-" + name + "]");
    const pane = find("pane"), host = find("host"), toggle = find("toggle");
    const value = find("value"), bookmarks = find("bookmarks"), status = find("status");
    const leftHost = root.querySelector("[data-volume-viewport]");
    const leftBookmarks = root.querySelector("[data-volume-bookmarks]");
    const label = document.createElement("span");
    label.className = "pointer-events-none absolute top-2 left-2 z-10 rounded bg-white px-2 py-1 text-[11px]";
    label.style.color = "#18242b";
    let right, option, driver, listeners, resize, changes, work = Promise.resolve();
    const state = find("state");
    const subscriptions = [];
    function syncBookmarks() {
        if (option === selectedVolumeOption(source)) {
            bookmarks.replaceChildren(...Array.from(leftBookmarks.options, o => o.cloneNode(true)));
        } else {
            bookmarks.replaceChildren(new Option("Choose contour", ""));
            const prefix = contourBookmarkPrefix(root.querySelector("[data-volume-inspection]"), option);
            try {
                for (const level of savedContours(prefix, Number(value.min), Number(value.max))) {
                    bookmarks.add(new Option(formatDensity(level), String(level)));
                }
            } catch {
                status.textContent = "Saved contours unavailable in this browser.";
            }
        }
        bookmarks.value = value.value;
    }
    function synchronize(from, to) {
        if (driver !== from) return;
        const snapshot = from.camera.getSnapshot();
        const target = to.camera.state;
        const changed = Object.keys(snapshot).some(key => Array.isArray(snapshot[key])
            ? snapshot[key].some((v, i) => v !== target[key][i])
            : snapshot[key] !== target[key]);
        if (changed) {
            to.camera.setState(snapshot, 0);
            to.requestDraw();
        }
    }
    function stop() {
        listeners?.abort();
        resize?.disconnect();
        changes?.disconnect();
        while (subscriptions.length) subscriptions.pop().unsubscribe();
        right?.dispose();
        right = null;
        host.replaceChildren();
        label.remove();
        pane.hidden = true;
        toggle.setAttribute("aria-pressed", "false");
        status.textContent = "";
        left.handleResize();
    }
    function enqueue(task) {
        work = work.then(task).catch(error => {
            stop();
            status.textContent = "Could not display contour comparison.";
            console.error("Contour comparison failed.", error);
        });
        return work;
    }
    async function loadRight(selected) {
        option = selected;
        driver = left.plugin.canvas3d;
        state.disabled = value.disabled = bookmarks.disabled = true;
        status.textContent = "Loading comparison…";
        await right.plugin.clear();
        await right.loadVolumeFromUrl({url: option.value, format: "ccp4", isBinary: true}, [],
            {entryId: option.dataset.volumeName});
        const volume = right.plugin.managers.volume.hierarchy.current.volumes[0];
        const grid = volume.cell.obj.data.grid;
        const voxels = grid.cells.data;
        const sameMap = option === selectedVolumeOption(source);
        const initial = sameMap ? Number(leftValue.value) :
            int8ToDensity(option, topOnePercentThreshold(voxelHistogram(voxels), voxels.length));
        shiftVolumeGrid(grid);
        const range = volumeDensityRange(option);
        value.min = range?.minimum ?? -128;
        value.max = range?.maximum ?? 127;
        syncBookmarks();
        const saved = Array.from(bookmarks.options).find(o => o.value && (!sameMap || Number(o.value) !== initial));
        value.value = saved?.value ?? initial;
        bookmarks.value = value.value;
        await addMolstarSurface(right, volume, densityToInt8(option, Number(value.value)) + 128);
        synchronize(driver, right.plugin.canvas3d);
        state.disabled = value.disabled = bookmarks.disabled = false;
        status.textContent = option.dataset.volumeName;
    }
    async function start() {
        const primary = selectedVolumeOption(source);
        const choices = Array.from(source.options).filter(o => o.dataset.volumeKind === primary.dataset.volumeKind);
        state.replaceChildren(...choices.map(o => new Option(o.dataset.volumeName, o.value)));
        state.value = primary.value;
        state.parentElement.hidden = choices.length < 2;
        pane.hidden = false;
        right = await createVolumeViewer(host);
        await loadRight(primary);
        const a = left.plugin.canvas3d, b = right.plugin.canvas3d;
        driver = a;
        listeners = new AbortController();
        for (const [element, scene, peer] of [[root, a, b], [pane, b, a]]) {
            for (const event of ["pointerdown", "wheel", "keydown"]) {
                element.addEventListener(event, e => {
                    if (scene === b || !pane.contains(e.target)) driver = scene;
                }, {capture: true, passive: true, signal: listeners.signal});
            }
            subscriptions.push(scene.didDraw.subscribe(() => synchronize(scene, peer)));
        }
        const updateLabel = () => { label.textContent = selectedVolumeOption(source).dataset.volumeName + " · Left contour " + formatDensity(Number(leftValue.value)); };
        root.addEventListener("input", updateLabel, {signal: listeners.signal});
        root.addEventListener("change", updateLabel, {signal: listeners.signal});
        updateLabel();
        leftHost.appendChild(label);
        changes = new MutationObserver(syncBookmarks);
        changes.observe(leftBookmarks, {childList: true});
        resize = new ResizeObserver(() => right?.handleResize());
        resize.observe(host);
        left.handleResize();
        right.handleResize();
        synchronize(a, b);
        toggle.setAttribute("aria-pressed", "true");
        status.textContent = option.dataset.volumeName;
    }
    state.onchange = () => {
        const selected = Array.from(source.options).find(o => o.value === state.value);
        if (selected && right) enqueue(() => right && loadRight(selected));
    };
    toggle.onclick = () => enqueue(() => right ? stop() : start());
    function setLevel() {
        if (!right || !Number.isFinite(value.valueAsNumber) || !value.validity.valid) return;
        const level = value.valueAsNumber;
        bookmarks.value = value.value;
        enqueue(() => right && updateMolstarIsovalue(right, densityToInt8(option, level) + 128));
    }
    value.oninput = setLevel;
    bookmarks.onchange = () => {
        if (bookmarks.value) { value.value = bookmarks.value; setLevel(); }
    };
    return {close: () => enqueue(() => { if (right) stop(); })};
}

async function initializeMolstarVolumeViewer(root) {
    const sourceSelect = root.querySelector("[data-volume-source]");
    const backgroundSelect = root.querySelector("[data-volume-background]");
    const isovalueInput = root.querySelector("[data-volume-isovalue]");
    const isovalueText = root.querySelector("[data-volume-isovalue-text]");
    const resetButton = root.querySelector("[data-volume-reset]");
    const viewport = root.querySelector("[data-volume-viewport]");
    const host = root.querySelector("[data-volume-molstar]");
    const metadata = root.querySelector("[data-volume-metadata]");
    const loadingIndicator = root.querySelector("[data-volume-loading]");
    if (!window.molstar?.Viewer || [
        sourceSelect, backgroundSelect, isovalueInput, isovalueText,
        resetButton, viewport, host, metadata,
    ].some((element) => !element)) {
        return;
    }

    const viewer = await createVolumeViewer(host);
    const inspection = initializeInspection(root, viewer, isovalueInput, sourceSelect);
    const comparison = initializeContourComparison(root, viewer, sourceSelect, isovalueInput);
    const display = initializeVolumeDisplay(root, viewer, resetCameraView);
    function resetCameraView() {
        resetCamera(0);
        root.querySelector("[data-volume-clip]").value = "0";
    }
    const applyBackground = () => {
        const black = backgroundSelect.value === "black";
        const color = black ? 0x000000 : 0xffffff;
        viewport.style.backgroundColor = black ? "#000000" : "#ffffff";
        viewer.plugin.canvas3d?.setProps({renderer: {backgroundColor: color}});
    };
    const resetCamera = (durationMs) => viewer.plugin.canvas3d?.requestCameraReset({
        durationMs, snapshot: startingCameraSnapshot,
    });

    let isovalueUpdateTimer = null;
    let isovalueUpdatePromise = Promise.resolve();
    let defaultDensityValue = null;
    const applyIsovalue = (value) => {
        const renderValue = densityToInt8(selectedVolumeOption(sourceSelect), value) + 128;
        isovalueUpdatePromise = isovalueUpdatePromise
            .catch(() => {})
            .then(() => updateMolstarIsovalue(viewer, renderValue));
        return isovalueUpdatePromise;
    };

    const scheduleIsovalueUpdate = (value) => {
        if (!Number.isFinite(value)) {
            return;
        }
        inspection.sync();
        window.clearTimeout(isovalueUpdateTimer);
        isovalueUpdateTimer = window.setTimeout(() => {
            applyIsovalue(value).catch((error) => {
                console.error("Unable to update the Mol* iso value.", error);
            });
        }, 100);
    };

    const loadSelectedVolume = async () => {
        const option = selectedVolumeOption(sourceSelect);
        if (!option?.value) {
            return;
        }

        await comparison.close();
        await display.clear();
        inspection.clear();
        sourceSelect.disabled = true;
        isovalueInput.disabled = true;
        isovalueText.disabled = true;
        resetButton.disabled = true;
        metadata.textContent = formatVolumeMetadata(option);
        loadingIndicator?.classList.remove("hidden");
        window.clearTimeout(isovalueUpdateTimer);
        await isovalueUpdatePromise.catch(() => {});
        defaultDensityValue = null;
        try {
            await viewer.plugin.clear();
            await viewer.loadVolumeFromUrl(
                {url: option.value, format: "ccp4", isBinary: true},
                [],
                {entryId: option.dataset.volumeName || "solve3D"},
            );
            const volume = viewer.plugin.managers.volume.hierarchy.current.volumes[0];
            const grid = volume?.cell?.obj?.data?.grid;
            const voxels = grid?.cells?.data;
            const counts = voxelHistogram(voxels);
            const value = int8ToDensity(
                option, topOnePercentThreshold(counts, voxels.length),
            );
            // Mol* reverses surface orientation for negative contours. Shift
            // both voxels and contours so rendering is independent of that sign.
            shiftVolumeGrid(grid);
            configureIsovalueControl(option, isovalueInput, isovalueText, value);
            await addMolstarSurface(viewer, volume, densityToInt8(option, value) + 128);
            applyBackground();
            resetCamera(0);
            isovalueInput.disabled = false;
            isovalueText.disabled = false;
            defaultDensityValue = value;
            inspection.load(counts, option);
            display.load(option, volume);
        } catch (error) {
            console.error("Unable to load the Batch volume in Mol*.", error);
        } finally {
            sourceSelect.disabled = false;
            resetButton.disabled = defaultDensityValue === null;
            loadingIndicator?.classList.add("hidden");
        }
    };

    backgroundSelect.addEventListener("change", applyBackground);
    isovalueInput.addEventListener("input", () => {
        const value = Number(isovalueInput.value);
        isovalueText.value = formatDensity(value);
        scheduleIsovalueUpdate(value);
    });
    isovalueText.addEventListener("input", () => {
        const value = isovalueText.valueAsNumber;
        if (!Number.isFinite(value)) {
            return;
        }
        isovalueInput.value = String(value);
        scheduleIsovalueUpdate(Number(isovalueInput.value));
    });
    isovalueText.addEventListener("change", () => {
        isovalueText.value = formatDensity(Number(isovalueInput.value));
        inspection.commit();
    });
    resetButton.addEventListener("click", async () => {
        if (defaultDensityValue === null) {
            return;
        }
        window.clearTimeout(isovalueUpdateTimer);
        configureIsovalueControl(
            selectedVolumeOption(sourceSelect), isovalueInput, isovalueText,
            defaultDensityValue,
        );
        try {
            inspection.commit();
            inspection.sync();
            await applyIsovalue(defaultDensityValue);
            isovalueInput.disabled = false;
            isovalueText.disabled = false;
        } catch (error) {
            console.error("Unable to reset the Mol* iso value.", error);
        }
        root.querySelector("[data-volume-clip]").value = "0";
        resetCamera(250);
    });
    let pendingLoad = Promise.resolve();
    function queueLoad() {
        pendingLoad = pendingLoad.then(loadSelectedVolume);
        return pendingLoad;
    }
    sourceSelect.addEventListener("change", queueLoad);

    const resizeObserver = typeof ResizeObserver === "undefined"
        ? null
        : new ResizeObserver(() => viewer.handleResize());
    resizeObserver?.observe(host);
    window.addEventListener("pagehide", () => {
        window.clearTimeout(isovalueUpdateTimer);
        resizeObserver?.disconnect();
        comparison.close();
        display.dispose();
        viewer.dispose();
    }, {once: true});

    applyBackground();
    await queueLoad();
}

// Download control (see _cls3D_volume_viewer.html). Downloads always fetch the
// SIMPLE job's own file named by the option's data-volume-download (or a menu
// item's href, rendered from the same path), never the compact Mol* copy behind
// the option's value, so they do not wait for Mol* to load.
const VOLUME_DOWNLOAD_ERROR_MS = 6000;
const volumeDownloadErrorTimers = new WeakMap();
let volumeDownloadFrame = null;
let pendingVolumeDownloadRoot = null;

function showVolumeDownloadError(root, visible) {
    const message = root.querySelector("[data-volume-download-error]");
    if (!message) {
        return;
    }
    window.clearTimeout(volumeDownloadErrorTimers.get(message));
    message.classList.toggle("hidden", !visible);
    if (visible) {
        volumeDownloadErrorTimers.set(message, window.setTimeout(
            () => message.classList.add("hidden"), VOLUME_DOWNLOAD_ERROR_MS,
        ));
    }
}

function volumeDownloadFrameName() {
    // One hidden frame per page receives the ZIP form posts: an attachment goes
    // to the download manager and never renders, so a document that does render
    // here is an error response, and the viewer page itself is never replaced.
    if (!volumeDownloadFrame) {
        volumeDownloadFrame = document.createElement("iframe");
        volumeDownloadFrame.name = "nice-volume-download";
        volumeDownloadFrame.hidden = true;
        volumeDownloadFrame.setAttribute("aria-hidden", "true");
        volumeDownloadFrame.addEventListener("load", () => {
            const root = pendingVolumeDownloadRoot;
            pendingVolumeDownloadRoot = null;
            if (!root) {
                return;
            }
            let frameDocument = null;
            try {
                frameDocument = volumeDownloadFrame.contentDocument;
            } catch (error) {
                frameDocument = null;
            }
            if (frameDocument?.URL === "about:blank") {
                return;
            }
            showVolumeDownloadError(root, true);
        });
        document.body.appendChild(volumeDownloadFrame);
    }
    return volumeDownloadFrame.name;
}

function initializeVolumeDownload(root) {
    const sourceSelect = root.querySelector("[data-volume-source]");
    // Not "[data-volume-download]": every option carries that attribute (its URL)
    // and comes first, so the control has a name of its own.
    const control = root.querySelector("[data-volume-download-control]");
    if (!sourceSelect || !control) {
        return;
    }
    const links = control.querySelectorAll("[data-volume-download-link]");
    const items = control.querySelectorAll("[data-volume-download-item]");
    const toggle = control.querySelector("[data-volume-download-toggle]");
    const menu = control.querySelector("[data-volume-download-menu]");
    const form = control.querySelector("[data-volume-download-all]");

    const syncLinks = () => {
        const option = selectedVolumeOption(sourceSelect);
        const url = option?.dataset.volumeDownload;
        if (!url) {
            return;
        }
        const title = `download ${option.dataset.volumeName || "the displayed volume"} (.mrc)`;
        for (const link of links) {
            link.href = url;
            link.title = title;
        }
        // The menu offers each volume type of the displayed state; each item keeps
        // its own server-rendered href, and the displayed type is marked the way the
        // toolbar marks the selected kind button.
        for (const item of items) {
            const sameState = item.dataset.volumeDownloadState === option.dataset.volumeState;
            const displayed = sameState
                && item.dataset.volumeDownloadKind === option.dataset.volumeKind;
            item.classList.toggle("hidden", !sameState);
            item.classList.toggle("font-medium", displayed);
            item.classList.toggle("bg-streamring/20", displayed);
            if (displayed) {
                item.setAttribute("aria-current", "true");
            } else {
                item.removeAttribute("aria-current");
            }
        }
    };

    const setMenuOpen = (open) => {
        if (!toggle || !menu) {
            return;
        }
        menu.classList.toggle("hidden", !open);
        toggle.setAttribute("aria-expanded", String(open));
    };

    toggle?.addEventListener("click", (event) => {
        event.stopPropagation();
        setMenuOpen(menu.classList.contains("hidden"));
    });
    for (const link of [...links, ...items]) {
        link.addEventListener("click", () => setMenuOpen(false));
    }
    if (form) {
        // Created now, not on the first click, so the frame's own blank load is long over.
        form.target = volumeDownloadFrameName();
        form.addEventListener("submit", () => {
            pendingVolumeDownloadRoot = root;
            showVolumeDownloadError(root, false);
            setMenuOpen(false);
        });
    }
    document.addEventListener("click", (event) => {
        if (!control.contains(event.target)) {
            setMenuOpen(false);
        }
    });
    document.addEventListener("keydown", (event) => {
        if (event.key === "Escape") {
            setMenuOpen(false);
        }
    });

    sourceSelect.addEventListener("change", syncLinks);
    syncLinks();
}

// Hidden stage panels should not compete with navigation for volume downloads.
const volumeViewerObserver = new IntersectionObserver((entries, observer) => {
    for (const entry of entries) {
        if (!entry.isIntersecting) continue;
        observer.unobserve(entry.target);
        initializeMolstarVolumeViewer(entry.target).catch((error) => {
            console.error("Unable to initialize the Batch Mol* viewer.", error);
        });
    }
});

for (const root of document.querySelectorAll("[data-volume-viewer]")) {
    initializeVolumeDownload(root);
    volumeViewerObserver.observe(root);
}
