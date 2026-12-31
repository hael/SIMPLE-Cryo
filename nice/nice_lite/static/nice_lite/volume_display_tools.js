// Use the same grid and camera as the surface renderer for a ray-cast maximum.
function createMaximumProjection(canvas, grid) {
    const gl = canvas.getContext("webgl2", {
        alpha: false,
        preserveDrawingBuffer: true,
    });
    if (!gl) throw Error("Maximum intensity requires WebGL 2.");
    const { dimensions, get } = grid.cells.space;
    const [nx, ny, nz] = dimensions;
    if (Math.max(...dimensions) > gl.getParameter(gl.MAX_3D_TEXTURE_SIZE)) {
        throw Error("This map exceeds the GPU's 3D texture limit.");
    }
    const transform = grid.transform;
    let toWorld;
    if (transform.kind === "matrix") {
        toWorld = new DOMMatrix(transform.matrix).scale(nx, ny, nz);
    } else {
        const { min, max } = transform.fractionalBox;
        toWorld = new DOMMatrix(transform.cell.fromFractional)
            .translate(...min)
            .scale(...max.map((v, i) => v - min[i]));
    }
    const toTexture = new DOMMatrix()
        .translate(0.5 / nx, 0.5 / ny, 0.5 / nz)
        .multiply(toWorld.inverse());
    const program = gl.createProgram();
    function shader(type, source) {
        const obj = gl.createShader(type);
        gl.shaderSource(obj, source);
        gl.compileShader(obj);
        if (!gl.getShaderParameter(obj, gl.COMPILE_STATUS))
            throw Error(gl.getShaderInfoLog(obj));
        gl.attachShader(program, obj);
        gl.deleteShader(obj);
    }
    shader(
        gl.VERTEX_SHADER,
        `#version 300 es
        out vec2 uv;
        void main() {
            uv = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2) * 2.0 - 1.0;
            gl_Position = vec4(uv, 0, 1);
        }`,
    );
    shader(
        gl.FRAGMENT_SHADER,
        `#version 300 es
        precision highp float;
        precision highp sampler3D;
        in vec2 uv;
        out vec4 color;
        uniform sampler3D density;
        uniform mat4 unproject;
        uniform vec3 tint, background;
        uniform float cutoff;
        vec3 point(float z) {
            vec4 p = unproject * vec4(uv, z, 1.0);
            return p.xyz / p.w;
        }
        void main() {
            vec3 a = point(-1.0), b = point(1.0), dir = b - a;
            vec3 inv = 1.0 / mix(dir, vec3(1e-10), lessThan(abs(dir), vec3(1e-10)));
            vec3 t0 = -a * inv, t1 = (1.0 - a) * inv;
            vec3 low = min(t0,t1), high = max(t0,t1);
            float start = max(0.0,max(low.x,max(low.y,low.z)));
            float end = min(1.0,min(high.x,min(high.y,high.z)));
            color = vec4(background,1);
            if (end <= start) return;
            vec3 span = dir * (end-start);
            int steps = max(1,int(ceil(length(span * vec3(textureSize(density,0))))));
            float m = 0.0;
            for(int i=0;i<steps;i++) {
                vec3 p = a + dir*start + span*((float(i)+0.5)/float(steps));
                m = max(m,texture(density,p).r);
            }
            vec3 tone = m >= cutoff ? tint : vec3(0.5);
            color = vec4(mix(background,tone,m),1);
        }`,
    );
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS))
        throw Error(gl.getProgramInfoLog(program));
    gl.useProgram(program);
    const texture = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_3D, texture);
    gl.pixelStorei(gl.UNPACK_ALIGNMENT, 1);
    for (const axis of [
        gl.TEXTURE_WRAP_S,
        gl.TEXTURE_WRAP_T,
        gl.TEXTURE_WRAP_R,
    ]) {
        gl.texParameteri(gl.TEXTURE_3D, axis, gl.CLAMP_TO_EDGE);
    }
    gl.texParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.LINEAR);
    gl.texParameteri(gl.TEXTURE_3D, gl.TEXTURE_MAG_FILTER, gl.LINEAR);
    let bytes = grid.cells.data;
    if (
        grid.cells.space.dataOffset(1, 0, 0) !== 1 ||
        grid.cells.space.dataOffset(0, 1, 0) !== nx
    ) {
        bytes = new Uint8Array(nx * ny * nz);
        let offset = 0;
        for (let z = 0; z < nz; z++)
            for (let y = 0; y < ny; y++)
                for (let x = 0; x < nx; x++) {
                    bytes[offset++] = get(grid.cells.data, x, y, z);
                }
    }
    gl.texImage3D(
        gl.TEXTURE_3D,
        0,
        gl.R8,
        nx,
        ny,
        nz,
        0,
        gl.RED,
        gl.UNSIGNED_BYTE,
        bytes,
    );
    if (gl.getError() !== gl.NO_ERROR)
        throw Error("GPU volume texture allocation failed.");
    const loc = (name) => gl.getUniformLocation(program, name);
    const matrix = loc("unproject"),
        cutoff = loc("cutoff"),
        tint = loc("tint"),
        bg = loc("background");
    const rgb = (hex) =>
        [1, 3, 5].map(
            (start) => parseInt(hex.slice(start, start + 2), 16) / 255,
        );
    return {
        draw(camera, threshold, surface, background) {
            const inverse = toTexture.multiply(
                new DOMMatrix(camera.inverseProjectionView),
            );
            gl.viewport(0, 0, canvas.width, canvas.height);
            gl.uniformMatrix4fv(matrix, false, inverse.toFloat32Array());
            gl.uniform1f(cutoff, threshold / 255);
            gl.uniform3fv(tint, rgb(surface));
            gl.uniform3fv(bg, rgb(background));
            gl.drawArrays(gl.TRIANGLES, 0, 3);
        },
        dispose() {
            gl.deleteTexture(texture);
            gl.deleteProgram(program);
        },
    };
}

function initializeVolumeDisplay(root, viewer, resetView) {
    const control = (name) => root.querySelector('[data-tool="' + name + '"]');
    const scene = viewer.plugin.canvas3d,
        camera = scene.camera;
    const viewport = root.querySelector("[data-volume-viewport]");
    const surface = viewport.querySelector("[data-volume-molstar] canvas");
    function layer() {
        const canvas = document.createElement("canvas");
        canvas.style.cssText =
            "position:absolute;inset:0;width:100%;height:100%;pointer-events:none;z-index:1";
        viewport.appendChild(canvas);
        return canvas;
    }
    const maximum = layer(),
        overlay = layer(),
        pen = overlay.getContext("2d");
    maximum.hidden = true;
    const measurements = [];
    const resolutionColors = [0x2166ac, 0xe67e22];
    const cssColor = (hex) => "#" + hex.toString(16).padStart(6, "0");
    let resolutionVolume, resolutionRange;
    let current,
        primary,
        mask,
        projection,
        firstPoint,
        calibrated,
        capture,
        recorder,
        recordingDone;
    let pending = Promise.resolve();
    const report = (text) => {
        control("status").textContent = text;
    };
    function queue(action) {
        pending = pending.then(action).catch((error) => report(error.message));
        return pending;
    }
    const isMaximum = () => control("mode").value !== "Surface";
    const isSpinning = () =>
        control("spin").getAttribute("aria-pressed") === "true";
    function spin(on) {
        scene.setProps({
            trackball: {
                animate: on
                    ? {
                          name: "spin",
                          params: { speed: 1 / 6, axis: [0, -1, 0] },
                      }
                    : { name: "off", params: {} },
            },
        });
        control("spin").setAttribute("aria-pressed", String(on));
    }
    function redraw() {
        if (!current || !surface.width || !surface.height) return;
        for (const layer of [overlay, maximum]) {
            if (layer.width !== surface.width) layer.width = surface.width;
            if (layer.height !== surface.height) layer.height = surface.height;
        }
        if (projection && isMaximum()) {
            const level = Number(
                root.querySelector("[data-volume-histogram-level]").value,
            );
            projection.draw(
                camera,
                level,
                control("color").value,
                control("background").value,
            );
        }
        const w = overlay.width,
            h = overlay.height;
        const scale = w / (overlay.clientWidth || w);
        pen.clearRect(0, 0, w, h);
        pen.lineWidth = 2 * scale;
        pen.font = 13 * scale + "px system-ui";
        function label(text, x, y) {
            pen.strokeStyle = "#141920";
            pen.lineWidth = 4 * scale;
            pen.strokeText(text, x, y);
            pen.fillStyle = "white";
            pen.fillText(text, x, y);
            pen.lineWidth = 2 * scale;
        }
        function project(point) {
            const [x, y, z] = camera.project([], point);
            return z >= 0 && z <= 1 ? [x, h - y] : null;
        }
        if (!isMaximum()) {
            for (const pair of [
                ...measurements,
                ...(firstPoint ? [[firstPoint]] : []),
            ]) {
                const a = project(pair[0]),
                    b = pair[1] && project(pair[1]);
                if (!a || (pair[1] && !b)) continue;
                pen.strokeStyle = "#f39a36";
                pen.fillStyle = "#f39a36";
                for (const pt of b ? [a, b] : [a]) {
                    pen.beginPath();
                    pen.arc(...pt, 3 * scale, 0, 2 * Math.PI);
                    pen.fill();
                }
                if (b) {
                    pen.beginPath();
                    pen.moveTo(...a);
                    pen.lineTo(...b);
                    pen.stroke();
                    label(
                        distance(pair) + " Å",
                        (a[0] + b[0]) / 2,
                        (a[1] + b[1]) / 2 - 4 * scale,
                    );
                }
            }
        }
        if (calibrated && camera.state.mode === "orthographic") {
            const pixel = camera.getPixelSize(camera.state.target);
            const power = 10 ** Math.floor(Math.log10(pixel * 90 * scale));
            const size =
                ([5, 2, 1].find((v) => v * power <= pixel * 90 * scale) || 1) *
                power;
            const x = 16 * scale,
                y = h - 18 * scale;
            pen.fillStyle = "#111";
            pen.fillRect(
                x - scale,
                y - scale,
                size / pixel + 2 * scale,
                5 * scale,
            );
            pen.fillStyle = "white";
            pen.fillRect(x, y, size / pixel, 3 * scale);
            label(
                size.toPrecision(2).replace(/\.0$/, "") + " Å",
                x,
                y - 5 * scale,
            );
        }
        if (resolutionRange && !isMaximum()) {
            const [low, high] = resolutionRange;
            const bar = pen.createLinearGradient(14 * scale, 0, 174 * scale, 0);
            resolutionColors.forEach((color, i) =>
                bar.addColorStop(i, cssColor(color)),
            );
            pen.fillStyle = "#172129";
            pen.fillRect(8 * scale, 8 * scale, 174 * scale, 70 * scale);
            label("Local resolution (Å)", 14 * scale, 24 * scale);
            pen.fillStyle = bar;
            pen.fillRect(14 * scale, 29 * scale, 160 * scale, 10 * scale);
            label(String(low), 14 * scale, 54 * scale);
            const right = String(high);
            label(
                right,
                174 * scale - pen.measureText(right).width,
                54 * scale,
            );
            pen.fillStyle = "#999999";
            pen.fillRect(14 * scale, 61 * scale, 10 * scale, 10 * scale);
            label("No value", 30 * scale, 71 * scale);
        }
        if (capture) {
            capture.drawImage(
                isMaximum() ? maximum : surface,
                0,
                0,
                capture.canvas.width,
                capture.canvas.height,
            );
            capture.drawImage(
                overlay,
                0,
                0,
                capture.canvas.width,
                capture.canvas.height,
            );
        }
    }
    function distance([a, b]) {
        return Math.hypot(...a.map((v, i) => v - b[i])).toFixed(2);
    }
    let nextMeasurementId = 1;
    let measurementPrefix;
    const recordKeys = new Map();
    function restoreMeasurements(option) {
        const user = root.querySelector("[data-volume-inspection]").dataset.bookmarkUser;
        measurementPrefix = "simple:ruler:v1:" + JSON.stringify([user, option.value]) + ":";
        try {
            const records = [];
            for (const key of Object.keys(localStorage)) {
                if (!key.startsWith(measurementPrefix)) continue;
                let record;
                try { record = JSON.parse(localStorage.getItem(key)); } catch { continue; }
                if (!Number.isSafeInteger(record?.id) || record.id < 1 ||
                    !Array.isArray(record.pair) || record.pair.length !== 2 ||
                    !record.pair.every(p => Array.isArray(p) && p.length === 3 && p.every(Number.isFinite))) continue;
                records.push({ ...record, key });
            }
            records.sort((a, b) => a.id - b.id || a.key.localeCompare(b.key));
            for (const { id, pair, key } of records) {
                nextMeasurementId = Math.max(nextMeasurementId, id);
                addMeasurement(pair, key);
            }
        } catch {
            report("Browser storage is unavailable. Measurements will last for this session.");
        }
    }
    function addMeasurement(pair, savedKey) {
        measurements.push(pair);
        const id = nextMeasurementId++;
        const key = savedKey || measurementPrefix + Array.from(crypto.getRandomValues(new Uint32Array(4))).join("-");
        if (savedKey) recordKeys.set(pair, key);
        if (!savedKey) {
            try {
                localStorage.setItem(key, JSON.stringify({ id, pair }));
                recordKeys.set(pair, key);
            }
            catch { report("Measurement added for this session. Browser storage is unavailable."); }
        }
        const row = control("measurement-rows").insertRow();
        const heading = document.createElement("th");
        heading.scope = "row";
        heading.textContent = String(id);
        row.appendChild(heading);
        const length = distance(pair);
        const cell = row.insertCell();
        cell.dataset.tool = "distances";
        cell.textContent = length + " Å";
        const [start, end] = pair.map(point => point.map(value => value.toFixed(2)));
        row.insertCell().textContent = start.join(", ");
        row.insertCell().textContent = end.join(", ");
        const actions = row.insertCell();
        const button = (label, handler) => {
            const el = document.createElement("button");
            el.type = "button";
            el.textContent = label;
            el.setAttribute("aria-label", label + " measurement " + id);
            el.onclick = handler;
            actions.appendChild(el);
        };
        button("Copy", async () => {
            const header = ["Distance (Å)", "Start X (Å)", "Start Y (Å)", "Start Z (Å)",
                "End X (Å)", "End Y (Å)", "End Z (Å)"];
            const text = header.join("\t") + "\n" + [length, ...start, ...end].join("\t");
            try {
                if (navigator.clipboard?.writeText) {
                    await navigator.clipboard.writeText(text);
                } else {
                    // NICE can also run on HTTP on a laboratory network.
                    const field = document.createElement("textarea");
                    field.value = text;
                    field.style.cssText = "position:fixed;left:-9999px";
                    actions.appendChild(field);
                    try {
                        field.select();
                        if (!document.execCommand("copy")) throw Error("Clipboard unavailable");
                    } finally {
                        field.remove();
                    }
                }
                report("Copied measurement " + id + ".");
            } catch {
                report("Clipboard unavailable. Select the row values to copy them.");
            }
        });
        actions.appendChild(document.createTextNode(" · "));
        button("Delete", () => {
            try { if (recordKeys.has(pair)) localStorage.removeItem(key); }
            catch { report("Could not delete the saved measurement from browser storage."); return; }
            recordKeys.delete(pair);
            measurements.splice(measurements.indexOf(pair), 1);
            row.remove();
            control("measurement-list").hidden = measurements.length === 0;
            redraw();
            scene.requestDraw();
            report("Deleted measurement " + id + ".");
        });
        control("measurement-list").hidden = false;
    }
    const frame = scene.didDraw.subscribe(redraw);
    const clicks = scene.interaction.click.subscribe(
        ({ position, current: loci }) => {
            if (
                !control("measure").checked ||
                !position ||
                isMaximum() ||
                !calibrated
            )
                return;
            if (
                loci?.repr !== primary?.representations[0]?.cell.obj?.data?.repr
            )
                return;
            if (firstPoint) {
                addMeasurement([firstPoint, [...position]]);
                firstPoint = null;
            } else firstPoint = [...position];
            redraw();
        },
    );
    function resetMeasurements() {
        recordKeys.clear();
        measurements.length = 0;
        firstPoint = null;
        control("measurement-rows").replaceChildren();
        control("measurement-list").hidden = true;
        nextMeasurementId = 1;
        redraw();
    }
    function updateAvailability() {
        const mip = isMaximum();
        control("measure").disabled = mip || !calibrated;
        control("mask").disabled = mip;
        control("locres").disabled = mip;
        control("locres-range").hidden = mip || !resolutionRange;
        control("color").disabled = Boolean(resolutionRange);
        control("threshold").disabled = mip || !control("mask").checked;
        control("opacity").disabled = control("threshold").disabled;
    }
    async function styleVolume(volume, params, color) {
        const rep = volume?.representations[0]?.cell?.transform;
        if (!rep) return;
        await viewer.plugin
            .build()
            .to(rep.ref)
            .update({
                ...rep.params,
                type: {
                    ...rep.params.type,
                    params: { ...rep.params.type.params, ...params },
                },
                colorTheme: {
                    ...rep.params.colorTheme,
                    params: { ...rep.params.colorTheme.params, value: color },
                },
            })
            .commit();
    }
    async function setDensityTheme(colorTheme) {
        const rep = primary.representations[0].cell.transform;
        await viewer.plugin
            .build()
            .to(rep.ref)
            .update({ ...rep.params, colorTheme })
            .commit();
    }

    async function readResolution() {
        const url = new URL(current.value, location.href);
        url.searchParams.set("overlay", "local-resolution");
        const response = await fetch(url);
        if (!response.ok) {
            throw Error(
                response.status === 409
                    ? "Local resolution and density grids differ."
                    : response.status === 404
                      ? "No matching SIMPLE local-resolution map."
                      : "Could not load the local-resolution map.",
            );
        }
        const blob = URL.createObjectURL(await response.blob());
        try {
            await viewer.loadVolumeFromUrl(
                { url: blob, format: "ccp4", isBinary: true },
                [],
                { entryId: "local-resolution" },
            );
        } finally {
            URL.revokeObjectURL(blob);
        }
        const added =
            viewer.plugin.managers.volume.hierarchy.current.volumes.at(-1);
        const grid = added.cell.obj.data.grid;
        const values =
            grid.cells.data instanceof Float32Array
                ? grid.cells.data
                : Float32Array.from(grid.cells.data);
        let lo = Infinity,
            hi = -Infinity;
        for (let i = 0; i < values.length; i++) {
            const value = values[i];
            if (!Number.isFinite(value) || value <= 0) {
                // Mol*'s external-volume theme uses defaultColor for missing samples.
                values[i] = NaN;
            } else {
                lo = Math.min(lo, value);
                hi = Math.max(hi, value);
            }
        }
        if (!Number.isFinite(lo))
            throw Error("The map has no positive local-resolution values.");
        grid.cells = { ...grid.cells, data: values };
        control("locres-low").value = String(Number(lo.toPrecision(5)));
        const low = control("locres-low").valueAsNumber;
        const high = Number(hi.toPrecision(5));
        control("locres-high").value = String(high > low ? high : low + 1);
        return added;
    }

    async function applyResolutionRange() {
        const low = control("locres-low").valueAsNumber;
        const high = control("locres-high").valueAsNumber;
        if (!(
            Number.isFinite(low) &&
            Number.isFinite(high) &&
            low > 0 &&
            high > low
        )) {
            if (resolutionRange) {
                control("locres-low").value = resolutionRange[0];
                control("locres-high").value = resolutionRange[1];
            }
            throw Error(
                "Enter two positive Å values with high greater than low.",
            );
        }
        const theme =
            viewer.plugin.representation.volume.themes.colorThemeRegistry.get(
                "external-volume",
            );
        await setDensityTheme({
            name: "external-volume",
            params: {
                ...theme.defaultValues,
                volume: { ref: resolutionVolume.cell.transform.ref },
                coloring: {
                    name: "absolute-value",
                    params: {
                        domain: { name: "custom", params: [low, high] },
                        list: { kind: "interpolate", colors: resolutionColors },
                    },
                },
                defaultColor: 0x999999,
            },
        });
        resolutionRange = [low, high];
        report("");
        updateAvailability();
        scene.requestDraw();
    }

    control("locres").onchange = () =>
        queue(async () => {
            try {
                if (control("locres").checked) {
                    resolutionVolume ??= await readResolution();
                    await applyResolutionRange();
                } else {
                    await setDensityTheme({
                        name: "uniform",
                        params: {
                            value: parseInt(
                                control("color").value.slice(1),
                                16,
                            ),
                        },
                    });
                    resolutionRange = null;
                }
            } catch (error) {
                control("locres").checked = Boolean(resolutionRange);
                report(error.message);
            }
            updateAvailability();
            scene.requestDraw();
        });
    for (const name of ["locres-low", "locres-high"]) {
        control(name).onchange = () => queue(applyResolutionRange);
    }

    function styleMask() {
        if (!mask) return;
        const level = control("threshold").valueAsNumber;
        if (!Number.isFinite(level)) return;
        return styleVolume(
            mask,
            {
                alpha: control("mask").checked
                    ? Number(control("opacity").value)
                    : 0,
                pickable: false,
                isoValue: { kind: "absolute", absoluteValue: level },
            },
            0x36aeca,
        );
    }
    control("mask").onchange = () =>
        queue(async () => {
            try {
                if (!mask && control("mask").checked) {
                    const url = new URL(current.value, location.href);
                    url.searchParams.set("overlay", "mask");
                    const response = await fetch(url);
                    if (!response.ok)
                        throw Error(
                            response.status === 409
                                ? "Mask and density grids differ."
                                : "No matching mask is available.",
                        );
                    const blob = URL.createObjectURL(await response.blob());
                    try {
                        await viewer.loadVolumeFromUrl(
                            { url: blob, format: "ccp4", isBinary: true },
                            [],
                            { entryId: "mask" },
                        );
                    } finally {
                        URL.revokeObjectURL(blob);
                    }
                    const volumes =
                        viewer.plugin.managers.volume.hierarchy.current.volumes;
                    const added = volumes[volumes.length - 1];
                    await addMolstarSurface(
                        viewer,
                        added,
                        control("threshold").valueAsNumber,
                        0x36aeca,
                        Number(control("opacity").value),
                    );
                    mask =
                        viewer.plugin.managers.volume.hierarchy.current.volumes.at(
                            -1,
                        );
                    // Hierarchy refs are immutable snapshots after state-tree updates.
                    primary =
                        viewer.plugin.managers.volume.hierarchy.current
                            .volumes[0];
                }
                await styleMask();
                report("");
            } catch (error) {
                control("mask").checked = false;
                report(error.message);
            }
            updateAvailability();
        });
    for (const name of ["threshold", "opacity"])
        control(name).onchange = () => queue(styleMask);
    control("mode").onchange = () => {
        try {
            if (isMaximum() && !projection)
                projection = createMaximumProjection(
                    maximum,
                    primary.cell.obj.data.grid,
                );
        } catch (error) {
            control("mode").value = "Surface";
            report(error.message);
        }
        maximum.hidden = !isMaximum();
        updateAvailability();
        redraw();
    };
    root.querySelector("[data-volume-isovalue]").addEventListener(
        "input",
        redraw,
    );
    control("reset").onclick = resetView;
    control("projection").onchange = () =>
        scene.setProps({
            camera: { mode: control("projection").value.toLowerCase() },
        });
    control("background").oninput = () =>
        scene.setProps({
            renderer: {
                backgroundColor: parseInt(
                    control("background").value.slice(1),
                    16,
                ),
            },
        });
    control("color").onchange = () =>
        queue(() =>
            styleVolume(
                primary,
                {},
                parseInt(control("color").value.slice(1), 16),
            ),
        );
    control("lighting").onchange = () => {
        const ambient = { Studio: 0.4, Soft: 0.75, Flat: 1 }[
            control("lighting").value
        ];
        scene.setProps({
            renderer: {
                ambientIntensity: ambient,
                light: [
                    {
                        inclination: 150,
                        azimuth: 320,
                        color: 0xffffff,
                        intensity: 1 - ambient,
                    },
                ],
            },
        });
    };
    control("outline").onchange = () =>
        scene.setProps({
            postprocessing: {
                outline: control("outline").checked
                    ? {
                          name: "on",
                          params: {
                              scale: 1,
                              threshold: 0.33,
                              color: 0x202020,
                              includeTransparent: true,
                          },
                      }
                    : { name: "off", params: {} },
            },
        });
    control("clear").onclick = () => {
        try {
            for (const key of recordKeys.values()) localStorage.removeItem(key);
        } catch {
            report("Could not clear all saved measurements from browser storage.");
            return;
        }
        resetMeasurements();
    };
    // Preserve the user's focus bindings outside measurement mode. A normal
    // primary click otherwise starts a camera transition after the first pick.
    const behaviors = viewer.plugin.state.behaviors;
    const focus = Array.from(behaviors.cells.values()).find((cell) =>
        cell.transform.transformer.id.endsWith(".camera-focus-loci"),
    );
    const focusParams = focus?.transform.params;
    async function setMeasurementFocus(active) {
        if (!focusParams) return;
        const params = active
            ? {
                  ...focusParams,
                  bindings: Object.fromEntries(
                      Object.entries(focusParams.bindings).map(
                          ([name, binding]) => [
                              name,
                              { ...binding, triggers: [] },
                          ],
                      ),
                  ),
              }
            : focusParams;
        await viewer.plugin.runTask(
            behaviors.updateTree(
                behaviors.build().to(focus.transform.ref).update(params),
            ),
        );
    }
    control("measure").onchange = () => {
        queue(() => setMeasurementFocus(control("measure").checked));
        firstPoint = null;
        report(
            control("measure").checked
                ? "Click two points on the density surface."
                : "",
        );
        redraw();
    };
    control("spin").onclick = () => spin(!isSpinning());
    function save(blob, extension) {
        const link = document.createElement("a");
        link.href = URL.createObjectURL(blob);
        link.download =
            (current.dataset.volumeName || "volume").replace(/[^\w.-]+/g, "-") +
            "." +
            extension;
        link.click();
        setTimeout(() => URL.revokeObjectURL(link.href), 60000);
    }
    function captureFrame() {
        const canvas = document.createElement("canvas");
        canvas.width = surface.width;
        canvas.height = surface.height;
        capture = canvas.getContext("2d");
        return new Promise((resolve) => {
            // A forced draw samples the WebGL buffer before the browser clears it.
            let sub;
            sub = scene.didDraw.subscribe(() => {
                if (sub) {
                    sub.unsubscribe();
                    resolve(canvas);
                }
            });
            scene.requestDraw();
        });
    }
    control("png").onclick = async () => {
        await pending;
        if (capture) return;
        try {
            const canvas = await captureFrame();
            const blob = await new Promise((resolve) =>
                canvas.toBlob(resolve, "image/png"),
            );
            if (!blob) throw Error("Image export failed.");
            save(blob, "png");
        } catch (error) {
            report(error.message);
        } finally {
            capture = null;
        }
    };
    control("video").onclick = async () => {
        await pending;
        if (capture) return;
        const snapshot = camera.getSnapshot(),
            wasSpinning = isSpinning();
        let stream, finishRecording;
        recordingDone = new Promise((resolve) => {
            finishRecording = resolve;
        });
        try {
            if (
                !window.MediaRecorder ||
                !HTMLCanvasElement.prototype.captureStream
            )
                throw Error("Video recording is unavailable in this browser.");
            const canvas = await captureFrame();
            stream = canvas.captureStream(30);
            const type = [
                "video/webm;codecs=vp9",
                "video/webm",
                "video/mp4",
            ].find((t) => MediaRecorder.isTypeSupported(t));
            if (!type) throw Error("No supported recording format.");
            recorder = new MediaRecorder(stream, { mimeType: type });
            const chunks = [];
            recorder.ondataavailable = (e) => {
                if (e.data.size) chunks.push(e.data);
            };
            const stopped = new Promise((resolve, reject) => {
                recorder.onstop = resolve;
                recorder.onerror = (e) => reject(e.error);
            });
            recorder.start();
            spin(true);
            report("Recording a six-second turntable…");
            const active = recorder;
            const timer = setTimeout(() => {
                if (active.state === "recording") active.stop();
            }, 6000);
            await stopped;
            clearTimeout(timer);
            if (current && chunks.length)
                save(
                    new Blob(chunks, { type }),
                    type.includes("mp4") ? "mp4" : "webm",
                );
            report("");
        } catch (error) {
            report(error.message);
        } finally {
            stream?.getTracks().forEach((track) => track.stop());
            capture = null;
            recorder = null;
            spin(wasSpinning);
            camera.setState(snapshot, 0);
            finishRecording();
            recordingDone = null;
        }
    };
    return {
        load(option, volume) {
            current = option;
            primary =
                viewer.plugin.managers.volume.hierarchy.current.volumes.find(
                    (v) => v.cell === volume.cell,
                );
            calibrated = ["volumeVoxelX", "volumeVoxelY", "volumeVoxelZ"].every(
                (k) => Number(option.dataset[k]) > 0,
            );
            restoreMeasurements(option);
            control("metadata").textContent = formatVolumeMetadata(option);
            updateAvailability();
            redraw();
        },
        async clear() {
            await pending;
            if (control("measure").checked) await setMeasurementFocus(false);
            if (recorder?.state === "recording") recorder.stop();
            if (recordingDone) await recordingDone;
            current = null;
            primary = null;
            mask = null;
            resolutionVolume = null;
            resolutionRange = null;
            control("locres").checked = false;
            spin(false);
            resetMeasurements();
            projection?.dispose();
            projection = null;
            maximum.hidden = true;
            for (const k of ["measure", "mask"]) control(k).checked = false;
            control("mode").value = "Surface";
            control("color").value = "#808080";
            control("background").value = "#ffffff";
            overlay
                .getContext("2d")
                .clearRect(0, 0, overlay.width, overlay.height);
            report("");
        },
        dispose() {
            frame.unsubscribe();
            clicks.unsubscribe();
            projection?.dispose();
            if (recorder?.state === "recording") recorder.stop();
        },
    };
}
