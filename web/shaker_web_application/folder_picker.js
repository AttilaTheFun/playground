// The platform half of the Swift source picker. The input gives us an
// ephemeral FileList, never a directory handle or write permission.
export function createFolderPicker() {
    let pending, files;
    return {
        choose() {
            if (pending || navigator.userActivation?.isActive === false) return false;
            const input = document.createElement("input");
            if (!("webkitdirectory" in input)) return false;
            input.type = "file";
            input.webkitdirectory = true;
            input.multiple = true;
            input.hidden = true;
            pending = new Promise(resolve => {
                const finish = selected => {
                    input.remove();
                    resolve(selected);
                };
                input.oncancel = () => finish(null);
                input.onchange = () => finish(Array.from(input.files || [])
                    .filter(file => file.name.toLowerCase().endsWith(".swift")));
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
        },
        async listing() {
            files = await pending;
            if (!files) return "";
            return JSON.stringify(files.map(file => ({ path: file.webkitRelativePath, size: file.size })));
        },
        async read(index) {
            const file = files?.[index];
            if (!file) throw Error("No file selected");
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
    };
}
