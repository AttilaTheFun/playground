export function base64(file) {
    if (!file.size) return "";
    return new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onerror = reader.onabort = () => reject(Error("Could not read the selected file"));
        reader.onload = () => resolve(reader.result.split(",")[1]);
        reader.readAsDataURL(file);
    });
}

// The platform half of the Swift source picker. The input gives us an
// ephemeral FileList, never a directory handle or write permission.
export function createFolderPicker() {
    window.addEventListener("keydown", navigateProject, true);
    // Browsers also send mouseenter for a tap. Keep just the input type
    // so a first finger tap need not bring up the software keyboard.
    let mouse = false;
    window.addEventListener("pointerdown", event => { mouse = event.pointerType === "mouse"; }, true);
    const types = {
        pptx: "application/vnd.openxmlformats-officedocument.presentationml.presentation",
        docx: "application/vnd.openxmlformats-officedocument.wordprocessingml.document",
        xlsx: "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet",
        csv: "text/csv",
        tsv: "text/tab-separated-values",
        pdf: "application/pdf"
    };
    const audioJobs = new Map();
    // Compile lazily once per page. Jobs share the immutable code only.
    // Terminating a worker drops its instance, sample bytes and scratch space.
    let audioModule;
    function processor() {
        if (!audioModule) {
            audioModule = fetch("./audio.wasm", {
                mode: "same-origin", credentials: "omit", redirect: "error",
            }).then(async response => {
                if (!response.ok) throw Error();
                return response.headers.get("Content-Type") === "application/wasm"
                    ? WebAssembly.compileStreaming(response)
                    : WebAssembly.compile(await response.arrayBuffer());
            }).catch(error => {
                audioModule = undefined;
                throw error;
            });
        }
        return audioModule;
    }
    window.addEventListener("pagehide", () => {
        for (const job of audioJobs.values()) job.cancel();
        stopMedia();
    });
    let pending, files, stopWatching;
    let reveal = 0;
    let playing;
    function stopMedia() {
        if (!playing) return;
        playing.pause();
        URL.revokeObjectURL(playing.src);
        playing = undefined;
    }
    function decoded(text, type) {
        const bytes = Uint8Array.fromBase64 ? Uint8Array.fromBase64(text)
            : Uint8Array.from(atob(text), c => c.charCodeAt(0));
        return new Blob([bytes], { type });
    }
    function choose(archive, media = "") {
        if (pending || navigator.userActivation?.isActive === false) return false;
        const input = document.createElement("input");
        input.type = "file";
        if (media) input.accept = media;
        else if (archive) input.accept = ".zip,application/zip";
        else {
            if (!("webkitdirectory" in input)) return false;
            input.webkitdirectory = true;
            input.multiple = true;
        }
        input.hidden = true;
        pending = new Promise(resolve => {
            const finish = selected => {
                input.remove();
                resolve(selected);
            };
            input.oncancel = () => finish(null);
            input.onchange = () => finish(Array.from(input.files || [])
                .filter(file => archive || media || file.name.toLowerCase().endsWith(".swift")));
        });
        document.body.appendChild(input);
        try {
            // Called synchronously by the Open menu action.
            if (input.showPicker) input.showPicker();
            else input.click();
            return true;
        } catch {
            input.remove();
            pending = undefined;
            return false;
        }
    }
    function download(name, blob) {
        const link = document.createElement("a");
        link.download = name;
        link.href = URL.createObjectURL(blob);
        link.click();
        setTimeout(() => URL.revokeObjectURL(link.href), 60000);
    }
    return {
        ...folderSources(),
        async examplesZIP() {
            const response = await fetch(new URL("assets/Examples.zip", import.meta.url),
                {mode: "same-origin", credentials: "omit", cache: "no-cache", redirect: "error"});
            if (!response.ok) throw Error("Examples unavailable");
            return base64(await response.blob());
        },
        downloadZIP(name, text) {
            download(name, decoded(text, "application/zip"));
        },
        downloadSource(name, text) {
            download(name, new Blob([text], { type: "text/plain;charset=utf-8" }));
        },
        choose() { return choose(false); },
        chooseZIP() { return choose(true); },
        mouseActivation() { return mouse; },
        chooseMedia(image) {
            return choose(false, image ? ".bmp,.png,.jpg,.jpeg,image/bmp,image/png,image/jpeg" : ".wav,audio/wav");
        },
        // Supply the editor with top-down RGB pixels. Swift owns the size
        // choice, the BMP codec and the resource published into the project.
        async pictureRGB(bytes, sourceWidth, sourceHeight, width, height) {
            if (bytes.length > 4194304 || sourceWidth < 1 || sourceHeight < 1 ||
                sourceWidth > 16384 || sourceHeight > 16384 || sourceWidth * sourceHeight > 16777216 ||
                width < 1 || height < 1 || width > 864 || height > 864) return new Uint8Array();
            const source = new Blob([bytes], { type: bytes[0] === 137 ? "image/png" : "image/jpeg" });
            const bitmap = await createImageBitmap(source);
            try {
                const rotated = bitmap.width !== sourceWidth || bitmap.height !== sourceHeight;
                if (rotated) {
                    if (bitmap.width !== sourceHeight || bitmap.height !== sourceWidth) return new Uint8Array();
                    [width, height] = [height, width];
                }
                const canvas = document.createElement("canvas");
                canvas.width = width;
                canvas.height = height;
                const context = canvas.getContext("2d", { alpha: false });
                context.fillStyle = "white";
                context.fillRect(0, 0, width, height);
                context.imageSmoothingQuality = "high";
                context.drawImage(bitmap, 0, 0, width, height);
                const { data } = context.getImageData(0, 0, width, height);
                const result = new Uint8Array(1 + width * height * 3);
                result[0] = rotated ? 1 : 0;
                for (let i = 0, j = 1; i < data.length; i += 4) {
                    result[j++] = data[i];
                    result[j++] = data[i + 1];
                    result[j++] = data[i + 2];
                }
                return result;
            } finally { bitmap.close(); }
        },
        chooseOffice(format) {
            if (format === "image") return choose(false, ".png,.jpg,.jpeg,image/png,image/jpeg");
            if (!Object.hasOwn(types, format) || format === "pdf") return false;
            return choose(false, "." + format + "," + types[format]);
        },
        downloadOffice(name, text) {
            const match = name.match(/^[^./\\][^/\\]*\.(pdf|pptx|docx|xlsx|csv|tsv)$/i);
            if (!match) return false;
            try {
                download(name, decoded(text, types[match[1].toLowerCase()]));
                return true;
            } catch { return false; }
        },
        downloadMedia(image, text) {
            download(image ? "Image.bmp" : "Audio.wav", decoded(text, image ? "image/bmp" : "audio/wav"));
        },
        async playMedia(text) {
            stopMedia();
            const player = new Audio(URL.createObjectURL(decoded(text, "audio/wav")));
            playing = player;
            player.onended = () => { if (playing === player) stopMedia(); };
            try { await player.play(); }
            catch (error) {
                if (playing !== player) return;
                stopMedia();
                throw error;
            }
        },
        stopMedia,
        processAudio(id, input, preview) {
            return new Promise((resolve, reject) => {
                if (typeof preview !== "boolean" || audioJobs.has(id) || input.length > 8 * 1024 * 1024) {
                    reject(Error("Audio processing unavailable"));
                    return;
                }
                // Analysis and preview each own one worker. Replace the old
                // owner now, before a delayed cancellation reaches the host.
                for (const job of audioJobs.values()) {
                    if (job.preview === preview) job.cancel();
                }
                let worker;
                function finish(result) {
                    if (audioJobs.get(id)?.cancel !== finish) return;
                    audioJobs.get(id).signal(-1);
                    audioJobs.delete(id);
                    input = "";
                    clearTimeout(timer);
                    worker?.terminate();
                    if (typeof result === "string") resolve(result);
                    else reject(Error("Audio processing stopped"));
                }
                const timer = setTimeout(finish, 60_000);
                // The Swift reader sleeps until a new fraction or termination.
                // Retain only the newest value while it handles a prior event.
                let latest = 0, waiting;
                const job = {
                    preview, cancel: finish,
                    signal(value) {
                        latest = value;
                        waiting?.(value);
                        waiting = undefined;
                    },
                    next(after) {
                        if (latest > after) return Promise.resolve(latest);
                        if (waiting) return Promise.resolve(-1);
                        return new Promise(resolve => { waiting = resolve; });
                    },
                };
                audioJobs.set(id, job);
                processor().then(module => {
                    // New requests can replace this one while the module
                    // compiles, or in this same turn when it's already cached.
                    if (audioJobs.get(id)?.cancel !== finish) return;
                    worker = new Worker("./audio_worker.js", { type: "module" });
                    worker.onmessage = ({ data }) => {
                        if (audioJobs.get(id) !== job) return;
                        const value = data?.progress;
                        if (Number.isFinite(value) && value >= 0 && value <= 1) {
                            if (value > latest) job.signal(value);
                        } else finish(data);
                    };
                    worker.onerror = worker.onmessageerror = () => finish();
                    worker.postMessage({ module, input, report: !preview });
                }).catch(() => finish());
            });
        },
        nextAudioProgress(id, after) { return audioJobs.get(id)?.next(after) ?? Promise.resolve(-1); },
        cancelAudio(id) { audioJobs.get(id)?.cancel(); },
        // Browser counterpart of ImageIO thumbnails. Swift validates each
        // header, chooses the pixel size, and owns the returned object URL.
        async previewPicture(bytes, width, height, shrink) {
            if (bytes.length > 4194304 || width < 1 || width > 2048 || height < 1 || height > 2048) return "";
            const source = new Blob([bytes], { type: bytes[0] === 137 ? "image/png" : "image/jpeg" });
            if (!shrink) return URL.createObjectURL(source);
            const bitmap = await createImageBitmap(source, {
                resizeWidth: width, resizeHeight: height, resizeQuality: "high", imageOrientation: "none",
            });
            try {
                const canvas = new OffscreenCanvas(width, height);
                canvas.getContext("2d").drawImage(bitmap, 0, 0, width, height);
                return URL.createObjectURL(await canvas.convertToBlob({ type: "image/png" }));
            } finally { bitmap.close(); }
        },
        releasePicture(url) { URL.revokeObjectURL(url); },
        async listing() {
            files = await pending;
            if (!files) return "";
            return JSON.stringify(files.map(file => ({ path: file.webkitRelativePath || file.name, size: file.size })));
        },
        async read(index) {
            const file = files?.[index];
            if (!file) throw Error("No file selected");
            return base64(file);
        },
        releaseSelection() {
            pending = files = undefined;
        },
        watchSourceEditor(folder) {
            requestAnimationFrame(() => {
                stopWatching?.();
                stopWatching = watchSourceEditor(folder);
            });
        },
        revealFile(folder, slot, compact) {
            // Isomer's lazy List scrolls to a row, but the selected file
            // can be nested deep inside one row of disclosure groups.
            // Wait for expansion, then only scroll the requested picker.
            if (!/^folder-[0-9a-f-]{36}$/i.test(folder) || !Number.isInteger(slot) || slot < 0 || slot >= 2048) return;
            const ticket = ++reveal;
            requestAnimationFrame(() => requestAnimationFrame(() => {
                if (ticket !== reveal) return;
                const scope = (compact ? "files-" : "sidebar-") + folder;
                const picker = document.querySelector('[data-vid="' + scope + '"]');
                const row = picker?.querySelector('[data-vid="' + folder + '-row-' + slot + '"]');
                if (row?.getClientRects().length) row.scrollIntoView({ block: "nearest", inline: "nearest" });
            }));
        },
    };
}

// Match the exact font metrics and scroll position of Isomer's nonwrapping
// source field. SwiftUI owns the buttons, their actions and accessible names.
// A compact picker, wrapped text, or overlapping declarations keep the list.
function watchSourceEditor(folder) {
    if (!/^folder-[0-9a-f-]{36}$/i.test(folder)) return;
    const selector = '[data-testid="source-editor-' + folder + '"]';
    let region;
    const lifetime = new AbortController();
    const options = { signal: lifetime.signal, capture: true };
    let frame, field, list;
    const resize = new ResizeObserver(schedule);
    // Renderer updates can replace the region itself (for example after
    // Open Quickly). Rebind without retaining the displaced textarea.
    const changes = new MutationObserver(schedule);
    document.addEventListener("scroll", event => {
        if (event.target === field && list) list.style.translate = "0 " + -field.scrollTop + "px";
    }, options);
    document.addEventListener("focusin", event => {
        if (!list?.hasAttribute("data-aligned") || !list.contains(event.target)) return;
        const button = event.target.closest('[data-testid^="source-line-"]');
        if (!button) return;
        const top = button.offsetTop;
        if (top < field.scrollTop || top + button.offsetHeight > field.scrollTop + field.clientHeight)
            field.scrollTop = Math.max(0, top - field.clientHeight / 2);
    }, options);
    document.addEventListener("wheel", event => {
        if (!list?.hasAttribute("data-aligned") || !list.parentElement.contains(event.target)) return;
        event.preventDefault();
        field.scrollTop += event.deltaY * (event.deltaMode === 1 ? 20 : event.deltaMode === 2 ? field.clientHeight : 1);
    }, { ...options, passive: false });

    function schedule() {
        if (!frame) frame = requestAnimationFrame(update);
    }
    function clear() {
        if (!list) return;
        list.removeAttribute("data-aligned");
        list.style.translate = "";
        list = null;
    }
    function update() {
        frame = null;
        if (!region?.isConnected) {
            changes.disconnect();
            region = document.querySelector(selector);
            if (region) {
                changes.observe(region, { subtree: true, childList: true, attributes: true, attributeFilter: ["data-testid"] });
                // Only direct replacements along this ancestry matter. Avoid
                // observing the sidebar or a live preview's view hierarchy.
                for (let parent = region.parentElement; parent; parent = parent.parentElement)
                    changes.observe(parent, { childList: true });
            }
        }
        const area = region?.querySelector('textarea[aria-label="Code"]');
        if (field !== area) {
            resize.disconnect();
            field = area;
            if (field) resize.observe(field);
        }
        const next = region?.querySelector('[data-testid="source-launches"]');
        if (next !== list) clear();
        if (!field || !next) return;
        list = next;
        const style = getComputedStyle(field);
        const height = parseFloat(style.lineHeight);
        const rows = Array.from(list.querySelectorAll('[data-testid^="source-line-"]'));
        const lines = rows.map(button => Number(button.dataset.testid.slice("source-line-".length)));
        if (style.whiteSpace !== "pre" || !(height >= 18) || new Set(lines).size !== lines.length) {
            clear();
            return;
        }
        const start = field.clientTop + parseFloat(style.paddingTop) + (height - 18) / 2;
        list.setAttribute("data-aligned", "");
        list.style.translate = "0 " + -field.scrollTop + "px";
        rows.forEach((button, index) => {
            button.style.setProperty("--source-top", start + (lines[index] - 1) * height + "px");
        });
    }
    schedule();
    return () => {
        changes.disconnect();
        resize.disconnect();
        lifetime.abort();
        if (frame) cancelAnimationFrame(frame);
        clear();
    };
}

// Keyboard navigation is scoped to package rows. Leave editor, search,
// picker and dialog keys to their respective controls. The SwiftUI model
// owns expansion, selection and the disclosure buttons' stable keys.
function navigateProject(event) {
    if (!["ArrowDown", "ArrowUp", "ArrowRight", "ArrowLeft"].includes(event.key)
        || event.altKey || event.ctrlKey || event.metaKey || event.shiftKey
        || event.defaultPrevented || event.isComposing) return;
    const project = event.target.closest?.('[data-vid^="sidebar-folder-"], [data-vid^="files-folder-"]');
    if (!project || event.target.closest("input, textarea, [contenteditable]")) return;
    const groups = project.dataset.vid.startsWith("files-")
        ? [project] : document.querySelectorAll('[data-vid^="sidebar-folder-"]');
    const rows = [];
    for (const group of groups) {
        for (const label of group.querySelectorAll("[data-testid]")) {
            const key = label.dataset.testid;
            if (!/^(branch-(open|closed)|swift-file|requirement|dependency|product|content)-/.test(key)) continue;
            const branch = key.startsWith("branch-");
            const button = '[role="button"]';
            // Package.swift has a separate nested button for reading the file.
            if (!branch && label.closest('[data-testid^="branch-"]')) continue;
            const control = branch ? label.closest(button) : label.matches(button) ? label : label.querySelector(button) ?? label;
            if (!control || !control.getClientRects().length) continue;
            rows.push({ key, control, branch });
        }
    }
    const index = rows.findIndex(row => row.control.contains(event.target));
    if (index < 0) return;
    event.preventDefault();
    event.stopPropagation();

    function focus(control) {
        if (!control.hasAttribute("tabindex")) control.tabIndex = -1;
        control.focus({ preventScroll: true });
        control.scrollIntoView({ block: "nearest", inline: "nearest" });
    }
    const row = rows[index];
    if (event.key === "ArrowUp" || event.key === "ArrowDown") {
        const next = rows[index + (event.key === "ArrowUp" ? -1 : 1)];
        if (next) focus(next.control);
        return;
    }
    const expand = event.key === "ArrowRight";
    if (!row.branch || row.key.startsWith("branch-open-") === expand) return;
    const nextKey = row.key.replace(/^branch-(open|closed)-/, expand ? "branch-open-" : "branch-closed-");
    row.control.click();
    // A disclosure can be rebuilt by the renderer. Restore focus only if
    // no other control has received it in the meantime.
    requestAnimationFrame(() => {
        if (document.activeElement !== document.body && !row.control.contains(document.activeElement)) return;
        const next = Array.from(project.querySelectorAll('[data-testid^="branch-"]'))
            .find(node => node.dataset.testid === nextKey)?.closest('[role="button"]');
        if (next) focus(next);
    });
}

// Browser packages store canonical Base64. Compare every byte, including
// the final partial group on browsers without typed-array Base64 support.
function sameTool(text, bytes) {
    if (typeof text !== "string" || text.length !== 4 * Math.ceil(bytes.length / 3)) return false;
    if (typeof bytes.toBase64 === "function") return text === bytes.toBase64();
    let binary;
    try { binary = atob(text); } catch { return false; }
    if (binary.length !== bytes.length) return false;
    for (let i = 0; i < bytes.length; i++) if (binary.charCodeAt(i) !== bytes[i]) return false;
    const tail = bytes.length % 3;
    return !tail || text.endsWith(btoa(binary.slice(-tail)));
}

// Isomer's home is an in-memory snapshot per tab, so reading a file
// there before writing it would miss a second editor's changes. Keep
// folder source text only here. The app's home holds the names and UI
// selection. Neither this store nor this service is given to a guest.
function folderSources() {
    let opening;
    async function transaction(mode, perform) {
        opening ??= new Promise((resolve, reject) => {
            const request = indexedDB.open("shaker-folders", 1);
            request.onupgradeneeded = () => request.result.createObjectStore("sources");
            request.onerror = () => reject(request.error);
            request.onsuccess = () => {
                const database = request.result;
                database.onversionchange = () => { database.close(); opening = undefined; };
                resolve(database);
            };
        }).catch(error => { opening = undefined; throw error; });
        const database = await opening;
        return new Promise((resolve, reject) => {
            const tx = database.transaction("sources", mode);
            let result;
            tx.onabort = () => reject(tx.error || Error("Browser storage unavailable"));
            tx.oncomplete = () => resolve(result);
            try {
                perform(tx.objectStore("sources"), value => { result = value; });
            } catch (error) {
                tx.abort();
                reject(error);
            }
        });
    }
    function insert(store, folder, files) {
        files.forEach((source, slot) => store.add(source, [folder, slot]));
    }
    // A string key cannot collide with the [folder, slot] keys. Two tabs
    // can both fetch the catalog, but only one can install a starter.
    const starterKey = "examples-starter";
    return {
        async createSources(folder, text) {
            const files = JSON.parse(text);
            return transaction("readwrite", store => insert(store, folder, files));
        },
        async examples(index, text, restoring) {
            const candidate = index && JSON.parse(index);
            const files = index && JSON.parse(text);
            return transaction(index ? "readwrite" : "readonly", (store, finish) => {
                const request = store.get(starterKey);
                request.onsuccess = () => {
                    if (request.result === "removed") {
                        if (!restoring) return finish("removed");
                    } else if (request.result) return finish(JSON.stringify(request.result));
                    if (!candidate) return finish("");
                    insert(store, candidate.id, files);
                    store.put(candidate, starterKey);
                    finish(index);
                };
            });
        },
        async readSources(folder, selection) {
            // A program reads its manifest and every selected file at the
            // same revision, even if a different tab is actively editing.
            const slots = JSON.parse(selection);
            const values = [];
            await transaction("readonly", store => {
                slots.forEach((slot, index) => {
                    const request = store.get([folder, slot]);
                    request.onsuccess = () => { values[index] = request.result; };
                });
            });
            if (values.some(value => typeof value !== "string")) throw Error("Source is missing");
            return JSON.stringify(values);
        },
        async verifyTool(folder, slot, snapshot, module) {
            // Read the module, manifests, recipes and their resources at
            // exactly one revision. None of the project goes to a worker.
            const expected = JSON.parse(snapshot);
            const inputs = Object.entries(expected);
            if (!inputs.length || !Number.isInteger(slot) || slot < 0 || slot in expected ||
                !(module instanceof Uint8Array) || module.length < 8 || module.length > 32 * 1024 * 1024) return false;
            let matches = true, stored;
            await transaction("readonly", store => {
                const tool = store.get([folder, slot]);
                tool.onsuccess = () => { stored = tool.result; };
                for (const [key, text] of inputs) {
                    const request = store.get([folder, Number(key)]);
                    request.onsuccess = () => {
                        if (typeof text !== "string" || request.result !== text) matches = false;
                    };
                }
            });
            return matches && sameTool(stored, module);
        },
        async replaceSource(folder, slot, expected, source) {
            return transaction("readwrite", (store, finish) => {
                const key = [folder, slot];
                const request = store.get(key);
                request.onsuccess = () => {
                    if (request.result !== expected) return finish(false);
                    store.put(source, key);
                    finish(true);
                };
            });
        },
        // An instance edit depends on the model, its call site and both
        // manifests. Compare the whole snapshot before writing one file.
        async replaceChecked(folder, slot, snapshot, source) {
            const { count, expected } = JSON.parse(snapshot);
            if (!Number.isInteger(count) || slot < 0 || slot >= count ||
                typeof expected?.[slot] !== "string") return false;
            return transaction("readwrite", (store, finish) => {
                const inputs = Object.entries(expected);
                let pending = inputs.length, matches = true;
                // IndexedDB runs requests in order. No tab may append a file
                // between the Swift ZIP size check and the checked write.
                const next = store.get([folder, count]);
                next.onsuccess = () => { if (next.result !== undefined) matches = false; };
                for (const [key, text] of inputs) {
                    const request = store.get([folder, Number(key)]);
                    request.onsuccess = () => {
                        if (request.result !== text) matches = false;
                        if (--pending > 0) return;
                        if (matches) store.put(source, [folder, slot]);
                        finish(matches);
                    };
                }
            });
        },
        async publishedPaths(folder) {
            return transaction("readonly", (store, finish) => {
                const request = store.get([folder, "paths"]);
                request.onsuccess = () => finish(request.result ?? "");
            });
        },
        // Compare the recipe snapshot, then append the immutable bytes,
        // index and Swift source together. A concurrent append loses its
        // slot and must retry after refreshing the folder.
        async publishMember(folder, publication) {
            const {paths, values, slot, source, expected} = JSON.parse(publication);
            if (!Array.isArray(values) || !values.length || !values.every(value => typeof value === "string")) return false;
            const first = paths.length - values.length;
            if (first < 0 || (slot !== undefined &&
                (!Number.isInteger(slot) || slot < 0 || slot >= first ||
                 typeof expected[slot] !== "string" || typeof source !== "string"))) return false;
            const inputs = Object.entries(expected).map(([key, value]) => [Number(key), value]);
            if (!inputs.every(([key]) => Number.isInteger(key) && key >= 0 && key < first)) return false;
            // Queue all comparisons first. IndexedDB runs requests in order.
            // Only the last check may write, and every picture and the Swift
            // source are in this same transaction, including quota failures.
            return transaction("readwrite", (store, finish) => {
                for (let i = first; i < paths.length; i++) inputs.push([i, undefined]);
                let matches = true;
                const previous = store.get([folder, "paths"]);
                previous.onsuccess = () => {
                    if (previous.result !== undefined && previous.result !== JSON.stringify(paths.slice(0, first))) matches = false;
                };
                for (const [key, text] of inputs) {
                    const request = store.get([folder, key]);
                    request.onsuccess = () => {
                        if (request.result !== text) matches = false;
                        if (key !== paths.length - 1) return;
                        if (matches) {
                            values.forEach((value, i) => store.add(value, [folder, first + i]));
                            store.put(JSON.stringify(paths), [folder, "paths"]);
                            if (slot !== undefined) store.put(source, [folder, slot]);
                        }
                        finish(matches);
                    };
                }
            });
        },
        async removeSources(folder) {
            return transaction("readwrite", store => {
                store.delete(IDBKeyRange.bound([folder], [folder, []], false, true));
                const request = store.get(starterKey);
                request.onsuccess = () => {
                    if (request.result?.id === folder) store.put("removed", starterKey);
                };
            });
        },
    };
}
