// The platform half of the Swift source picker. The input gives us an
// ephemeral FileList, never a directory handle or write permission.
export function createFolderPicker() {
    let pending, files;
    let reveal = 0;
    function choose(archive) {
        if (pending || navigator.userActivation?.isActive === false) return false;
        const input = document.createElement("input");
        input.type = "file";
        if (archive) input.accept = ".zip,application/zip";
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
                .filter(file => archive || file.name.toLowerCase().endsWith(".swift")));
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
    return {
        ...folderSources(),
        choose() { return choose(false); },
        chooseOrbitZIP() { return choose(true); },
        async listing() {
            files = await pending;
            if (!files) return "";
            return JSON.stringify(files.map(file => ({ path: file.webkitRelativePath || file.name, size: file.size })));
        },
        async read(index) {
            const file = files?.[index];
            if (!file) throw Error("No file selected");
            // Empty files can produce just "data:" without a comma.
            if (file.size === 0) return "";
            return new Promise((resolve, reject) => {
                const reader = new FileReader();
                reader.onerror = reader.onabort = () => reject(Error("Could not read the selected file"));
                reader.onload = () => resolve(reader.result.split(",")[1]);
                reader.readAsDataURL(file);
            });
        },
        releaseSelection() {
            pending = files = undefined;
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
    const starterKey = "orbit-starter";
    return {
        async createSources(folder, text) {
            const files = JSON.parse(text);
            return transaction("readwrite", store => insert(store, folder, files));
        },
        async orbitStarter(index, text) {
            const candidate = index && JSON.parse(index);
            const files = index && JSON.parse(text);
            return transaction(index ? "readwrite" : "readonly", (store, finish) => {
                const request = store.get(starterKey);
                request.onsuccess = () => {
                    if (request.result) return finish(JSON.stringify(request.result));
                    if (!candidate) return finish("");
                    insert(store, candidate.id, files);
                    store.add(candidate, starterKey);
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
        async removeSources(folder) {
            return transaction("readwrite", store => {
                store.delete(IDBKeyRange.bound([folder], [folder, []], false, true));
                const request = store.get(starterKey);
                request.onsuccess = () => {
                    if (request.result?.id === folder) store.delete(starterKey);
                };
            });
        },
        downloadSource(name, text) {
            const link = document.createElement("a");
            link.download = name;
            link.href = URL.createObjectURL(new Blob([text], { type: "text/plain;charset=utf-8" }));
            link.click();
            setTimeout(() => URL.revokeObjectURL(link.href), 60000);
        },
    };
}
