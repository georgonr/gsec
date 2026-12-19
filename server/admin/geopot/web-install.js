// @license magnet:?xt=urn:btih:d3d9a9a6595521f9666a5e94cc830dab83b65699&dn=expat.txt MIT
//
// Geopot OS – web installer (gSec admin, /admin/geopot).
// Derived from the GrapheneOS web installer: https://github.com/GrapheneOS/grapheneos.org
// static/js/web-install.js @ fd6d36023e03d6db8a8deb588bf5679a271f8c5c, Copyright © 2014-2026 GrapheneOS, MIT.
// Changes (Geopot OS): own texts, releases from /admin/geopot/files (signed-in admin only), device shiba,
// detection of the connected device (read-only fastboot variables), release info. The installation procedure
// (unlock, download, flash including avb_custom_key, lock, key removal) is unchanged.
// Licenses: /admin/geopot/static/LICENSES.txt

import * as fastboot from "./fastboot/ffe7e270/fastboot.min.mjs";

const RELEASES_URL = "/admin/geopot/files";

const CACHE_DB_NAME = "GeopotBlobStore";
const CACHE_DB_VERSION = 1;

const Buttons = {
    DETECT_DEVICE: "detect-device",
    UNLOCK_BOOTLOADER: "unlock-bootloader",
    DOWNLOAD_RELEASE: "download-release",
    FLASH_RELEASE: "flash-release",
    LOCK_BOOTLOADER: "lock-bootloader",
    REMOVE_CUSTOM_KEY: "remove-custom-key"
};

const InstallerState = {
    DOWNLOADING_RELEASE: 0x1,
    INSTALLING_RELEASE: 0x2
};

let wakeLock = null;

const requestWakeLock = async () => {
    try {
        wakeLock = await navigator.wakeLock.request("screen");
        console.log("Wake lock has been set");
        wakeLock.addEventListener("release", async () => {
            console.log("Wake lock has been released");
        });
    } catch (error) {
        // if wake lock request fails - usually system related, such as battery
        throw new Error(`${error.name}, ${error.message}`, { cause: error });
    }
};

const releaseWakeLock = async () => {
    if (wakeLock !== null) {
        wakeLock.release().then(() => {
            wakeLock = null;
        });
    }
};

// reacquires the wake lock should the visibility of the document change and the wake lock is released
document.addEventListener("visibilitychange", async () => {
    if (wakeLock !== null && document.visibilityState === "visible") {
        await requestWakeLock();
    }
});

// This wraps XHR because getting progress updates with fetch() is overly complicated.
function fetchBlobWithProgress(url, onProgress) {
    let xhr = new XMLHttpRequest();
    xhr.open("GET", url);
    xhr.responseType = "blob";
    xhr.send();

    return new Promise((resolve, reject) => {
        xhr.onload = () => {
            if (xhr.status !== 200) {
                reject(xhr.status === 401 || xhr.status === 403
                    ? "Your admin session has expired – reload the page and sign in again."
                    : `${xhr.status} ${xhr.statusText}`);
            } else {
                resolve(xhr.response);
            }
        };
        xhr.onprogress = (event) => {
            onProgress(event.loaded / event.total);
        };
        xhr.onerror = () => {
            // onerror is called on network errors
            // status and statusText are populated with default values
            reject("Network request failed");
        };
    });
}

function setButtonState({ id, enabled }) {
    const button = document.getElementById(`${id}-button`);
    button.disabled = !enabled;
    return button;
}

class BlobStore {
    constructor() {
        this.db = null;
    }

    async _wrapReq(request, onUpgrade = null) {
        return new Promise((resolve, reject) => {
            request.onsuccess = () => {
                resolve(request.result);
            };
            request.oncomplete = () => {
                resolve(request.result);
            };
            request.onerror = () => {
                reject(request.error);
            };

            if (onUpgrade !== null) {
                request.onupgradeneeded = onUpgrade;
            }
        });
    }

    async _wrapTransaction(transaction) {
        return new Promise((resolve, reject) => {
            transaction.oncomplete = () => {
                resolve(transaction.result);
            };
            transaction.onerror = () => {
                reject(transaction.error);
            };
            transaction.onabort = () => {
                reject(transaction.error);
            };
        });
    }

    async init() {
        if (this.db === null) {
            this.db = await this._wrapReq(
                indexedDB.open(CACHE_DB_NAME, CACHE_DB_VERSION),
                (event) => {
                    let db = event.target.result;
                    db.createObjectStore("files", { keyPath: "name" });
                    /* no index needed for such a small database */
                }
            );
        }
    }

    async saveFile(name, blob) {
        const transaction = this.db.transaction(["files"], "readwrite");
        const request = transaction.objectStore("files").add({
            name: name,
            blob: blob,
        });
        await Promise.all([this._wrapTransaction(transaction), this._wrapReq(request)]);
    }

    async loadFile(name) {
        try {
            let obj = await this._wrapReq(
                this.db.transaction("files").objectStore("files").get(name)
            );
            return obj.blob;
        } catch {
            return null;
        }
    }

    async close() {
        this.db.close();
    }

    async download(url, onProgress = () => {}) {
        let filename = url.split("/").pop();
        let blob = await this.loadFile(filename);
        if (blob === null) {
            console.log(`Downloading ${url}`);
            blob = await fetchBlobWithProgress(url, onProgress);
            console.log("File downloaded, saving...");
            await this.saveFile(filename, blob);
            console.log("File saved");
        } else {
            console.log(
                `Loaded ${filename} from blob store, skipping download`
            );
        }

        return blob;
    }
}

class ButtonController {
    #map;

    constructor() {
        this.#map = new Map();
    }

    setEnabled(...ids) {
        ids.forEach((id) => {
            // Only enable button if it won't be disabled.
            if (!this.#map.has(id)) {
                this.#map.set(id, /* enabled = */ true);
            }
        });
    }

    setDisabled(...ids) {
        ids.forEach((id) => this.#map.set(id, /* enabled = */ false));
    }

    applyState() {
        this.#map.forEach((enabled, id) => {
            setButtonState({ id, enabled });
        });
        this.#map.clear();
    }
}

let installerState = 0;

let device = new fastboot.FastbootDevice();
let blobStore = new BlobStore();
let buttonController = new ButtonController();

async function ensureConnected(setProgress) {
    if (!device.isConnected) {
        setProgress("Connecting to device…");
        await device.connect();
    }
}

// Geopot OS: only reads bootloader variables (writes nothing)
const DEVICE_NAMES = { shiba: "Pixel 8" };

async function detectDevice(setProgress) {
    await ensureConnected(setProgress);
    setProgress("Reading device info…");
    let product = await device.getVariable("product");
    let unlocked = await device.getVariable("unlocked");
    let name = DEVICE_NAMES[product] ?? "unsupported device";
    let state = unlocked === "yes" ? "unlocked" : "locked";
    if (!supportedDevices.includes(product)) {
        throw new Error(`the connected device ${product} (${name}) is not supported by Geopot OS – only Pixel 8 (shiba) is supported`);
    }
    return `Connected: ${name} (${product}), bootloader ${state}.`;
}

async function unlockBootloader(setProgress) {
    await ensureConnected(setProgress);

    // Trying to unlock when the bootloader is already unlocked results in a FAIL,
    // so don't try to do it.
    if (await device.getVariable("unlocked") === "yes") {
        return "The bootloader is already unlocked.";
    }

    setProgress("Unlocking bootloader…");
    try {
        await device.runCommand("flashing unlock");
    } catch (error) {
        // FAIL = user rejected unlock
        if (error instanceof fastboot.FastbootError && error.status === "FAIL") {
            throw new Error("The bootloader was not unlocked, please try again.", { cause: error });
        } else {
            throw error;
        }
    }

    return "Bootloader unlocking started.";
}

const supportedDevices = ["shiba"];

async function getLatestRelease() {
    let product = await device.getVariable("product");
    if (!supportedDevices.includes(product)) {
        throw new Error(`the device model (${product}) is not supported by the Geopot OS installer`);
    }

    let metadataResp = await fetch(`${RELEASES_URL}/${product}-stable`);
    if (!metadataResp.ok) {
        throw new Error(metadataResp.status === 401 || metadataResp.status === 403
            ? "your admin session has expired – reload the page and sign in again"
            : `could not load release info (${metadataResp.status})`);
    }
    let metadata = await metadataResp.text();
    let releaseId = metadata.split(" ")[0];

    return `${product}-install-${releaseId}.zip`;
}

async function downloadRelease(setProgress) {
    await requestWakeLock();
    await ensureConnected(setProgress);

    setProgress("Finding the latest release…");
    let latestZip = await getLatestRelease();

    // Download and cache the zip as a blob
    setInstallerState({ state: InstallerState.DOWNLOADING_RELEASE, active: true });
    setProgress(`Downloading ${latestZip}…`);
    await blobStore.init();
    try {
        await blobStore.download(`${RELEASES_URL}/${latestZip}`, (progress) => {
            setProgress(`Downloading ${latestZip}…`, progress);
        });
    } finally {
        setInstallerState({ state: InstallerState.DOWNLOADING_RELEASE, active: false });
        await releaseWakeLock();
    }
    setProgress(`Downloaded ${latestZip}.`, 1.0);
}

async function reconnectCallback() {
    let statusField = document.getElementById("flash-release-status");
    statusField.textContent =
        "To continue the installation, reconnect the device by tapping here:";

    let reconnectButton = document.getElementById("flash-reconnect-button");
    let progressBar = document.getElementById("flash-release-progress");

    // Hide progress bar while waiting for reconnection
    progressBar.hidden = true;
    reconnectButton.hidden = false;

    reconnectButton.onclick = async () => {
        await device.connect();
        reconnectButton.hidden = true;
        progressBar.hidden = false;
    };
}

async function flashRelease(setProgress) {
    await requestWakeLock();
    await ensureConnected(setProgress);

    // Need to do this again because the user may not have clicked download if
    // it was cached
    setProgress("Finding the latest release…");
    let latestZip = await getLatestRelease();
    await blobStore.init();
    let blob = await blobStore.loadFile(latestZip);
    if (blob === null) {
        throw new Error("Download the release first.");
    }

    setProgress("Cancelling any pending OTA updates…");
    // Cancel snapshot update if in progress
    let snapshotStatus = await device.getVariable("snapshot-update-status");
    if (snapshotStatus !== null && snapshotStatus !== "none") {
        await device.runCommand("snapshot-update:cancel");
    }

    setProgress("Installing release…");
    setInstallerState({ state: InstallerState.INSTALLING_RELEASE, active: true });
    try {
        await device.flashFactoryZip(blob, true, reconnectCallback,
            (action, item, progress) => {
                let userAction = fastboot.USER_ACTION_MAP[action];
                let userItem = item === "avb_custom_key" ? "verified boot key (avb_custom_key)" : item;
                setProgress(`${userAction} ${userItem}…`, progress);
            }
        );
    } finally {
        setInstallerState({ state: InstallerState.INSTALLING_RELEASE, active: false });
        await releaseWakeLock();
    }

    return `Installed ${latestZip} on the device.`;
}

async function eraseNonStockKey(setProgress) {
    await ensureConnected(setProgress);

    setProgress("Erasing key…");
    try {
        await device.runCommand("erase:avb_custom_key");
    } catch (error) {
        console.log(error);
        throw error;
    }
    return "Key erased.";
}

async function lockBootloader(setProgress) {
    await ensureConnected(setProgress);

    setProgress("Locking bootloader…");
    try {
        await device.runCommand("flashing lock");
    } catch (error) {
        // FAIL = user rejected lock
        if (error instanceof fastboot.FastbootError && error.status === "FAIL") {
            throw new Error("The bootloader was not locked, please try again.", { cause: error });
        } else {
            throw error;
        }
    }

    return "Bootloader locking started.";
}

function addButtonHook(id, callback) {
    let statusContainer = document.getElementById(`${id}-status-container`);
    let statusField = document.getElementById(`${id}-status`);
    let progressBar = document.getElementById(`${id}-progress`);

    let statusCallback = (status, progress) => {
        if (statusContainer !== null) {
            statusContainer.hidden = false;
        }

        statusField.className = "";
        statusField.textContent = status;

        if (progress !== undefined) {
            progressBar.hidden = false;
            progressBar.value = progress;
        }
    };

    let button = setButtonState({ id, enabled: true });
    button.onclick = async () => {
        try {
            let finalStatus = await callback(statusCallback);
            if (finalStatus !== undefined) {
                statusCallback(finalStatus);
            }
        } catch (error) {
            let errorMessage;
            if (error instanceof DOMException && error.name === "QuotaExceededError") {
                // provide a more descriptive message than "Error: QuotaExceededError"
                errorMessage = "the browser exceeded its storage quota – there may not be enough disk space or you are using a private window";
            } else if (typeof(error) === "object" && error.message != null && error.message !== "") {
                errorMessage = error.message;
            } else {
                // sometimes non-error objects are thrown
                // display its string representation instead of "Error: undefined"
                errorMessage = error.toString();
            }
            statusCallback(`Error: ${errorMessage}`);
            statusField.className = "error-text";
            await releaseWakeLock();
            // Rethrow the error so it shows up in the console
            throw error;
        }
    };
}

function setInstallerState({ state, active }) {
    if (active) {
        installerState |= state;
    } else {
        installerState &= ~state;
    }
    invalidateInstallerState();
}

function isInstallerStateActive(state) {
    return (installerState & state) === state;
}

function invalidateInstallerState() {
    if (isInstallerStateActive(InstallerState.DOWNLOADING_RELEASE)) {
        buttonController.setDisabled(Buttons.DOWNLOAD_RELEASE);
    } else {
        buttonController.setEnabled(Buttons.DOWNLOAD_RELEASE);
    }

    let disableWhileInstalling = [
        Buttons.DOWNLOAD_RELEASE,
        Buttons.FLASH_RELEASE,
        Buttons.LOCK_BOOTLOADER,
        Buttons.REMOVE_CUSTOM_KEY,
    ];
    if (isInstallerStateActive(InstallerState.INSTALLING_RELEASE)) {
        buttonController.setDisabled(...disableWhileInstalling);
    } else {
        buttonController.setEnabled(...disableWhileInstalling);
    }

    buttonController.applyState();
}

function safeToLeave() {
    return installerState === 0;
}

// Geopot OS: current release info (stable channel metadata + checksums), display only
async function showReleaseInfo() {
    const info = document.getElementById("release-info");
    try {
        const meta = (await (await fetch(`${RELEASES_URL}/shiba-stable`)).text()).trim().split(" ");
        const built = new Date(Number(meta[1]) * 1000);
        info.textContent = `Current release for Pixel 8: ${meta[0]} (built ${built.toLocaleString("en-GB", { dateStyle: "medium", timeStyle: "short" })}), file shiba-install-${meta[0]}.zip`;
        const sums = await fetch(`${RELEASES_URL}/SHA256SUMS`);
        if (sums.ok) {
            document.getElementById("release-sums").textContent = (await sums.text()).trim();
            document.getElementById("release-sums-container").hidden = false;
        }
    } catch (error) {
        info.textContent = "Could not load release info.";
        info.className = "error-text";
    }
}

// This doesn't really hurt, and because this page is exclusively for web install,
// we can tolerate extra logging in the console in case something goes wrong.
fastboot.setDebugLevel(2);

fastboot.configureZip({
    workerScripts: {
        inflate: ["/admin/geopot/static/fastboot/ffe7e270/vendor/z-worker-pako.js", "pako_inflate.min.js"],
    },
});

showReleaseInfo();

if ("usb" in navigator) {
    addButtonHook(Buttons.DETECT_DEVICE, detectDevice);
    addButtonHook(Buttons.UNLOCK_BOOTLOADER, unlockBootloader);
    addButtonHook(Buttons.DOWNLOAD_RELEASE, downloadRelease);
    addButtonHook(Buttons.FLASH_RELEASE, flashRelease);
    addButtonHook(Buttons.LOCK_BOOTLOADER, lockBootloader);
    addButtonHook(Buttons.REMOVE_CUSTOM_KEY, eraseNonStockKey);

    if (navigator.storage && navigator.storage.estimate) {
        navigator.storage.estimate().then(estimate => {
            // Currently factory images are ~1700MiB
            // Show a warning if the estimated space is below 2000MiB
            if (estimate.quota !== 0 && estimate.quota < 2000 * 1024 * 1024) {
                document.getElementById("quota-warning-text").hidden = false;
            }
        });
    }
} else {
    console.log("WebUSB unavailable");
    for (const btnId in Buttons) {
        const elementId = Buttons[btnId];
        const statusContainer = document.getElementById(`${elementId}-status-container`);
        const statusField = document.getElementById(`${elementId}-status`);
        if (statusContainer !== null) {
            statusContainer.hidden = false;
        }
        statusField.className = "error-text";
        statusField.textContent = "Unavailable – this browser does not support WebUSB. See Prerequisites (Chrome or Edge).";
    }
}

// This will create an alert box to stop the user from leaving the page during actions
window.addEventListener("beforeunload", event => {
    if (!safeToLeave()) {
        console.log("User tried to leave the page whilst unsafe to leave!");
        event.returnValue = "";
    }
});

// @license-end
