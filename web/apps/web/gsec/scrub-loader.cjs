/*
GSEC: webpack loader that removes the retired brand words from third-party modules (see scrub-common.cjs).
Runs after source-map-loader, so the incoming source map (sourcesContent, names) is scrubbed too.
*/

"use strict";

const { ANY, sameLength, zxcvbnDrop, scrubJsonValue } = require("./scrub-common.cjs");

// packages where the words occur by coincidence and a same-length replacement is known to be safe
const KNOWN = /node_modules[\\/](@zxcvbn-ts[\\/]language-[a-z]+|emojibase-data|posthog-js|pdfjs-dist)[\\/]/;

function scrubMap(map) {
    if (!map) return map;
    const m = typeof map === "string" ? JSON.parse(map) : { ...map };
    if (Array.isArray(m.sourcesContent)) m.sourcesContent = m.sourcesContent.map((s) => (s ? sameLength(s) : s));
    if (Array.isArray(m.names)) m.names = m.names.map(sameLength);
    if (Array.isArray(m.sources)) m.sources = m.sources.map(sameLength);
    return typeof map === "string" ? JSON.stringify(m) : m;
}

module.exports = function gsecScrubLoader(content, map, meta) {
    const text = Buffer.isBuffer(content) ? content.toString("utf8") : content;
    const mapHit = map && ANY.test(typeof map === "string" ? map : JSON.stringify(map));
    if (!ANY.test(text)) {
        this.callback(null, content, mapHit ? scrubMap(map) : map, meta);
        return;
    }
    const file = this.resourcePath;
    let out;
    if (/\.json$/i.test(file)) {
        out = JSON.stringify(scrubJsonValue(JSON.parse(text)));
    } else if (KNOWN.test(file)) {
        out = sameLength(/@zxcvbn-ts/.test(file) ? zxcvbnDrop(text) : text);
    } else {
        this.emitError(
            new Error(
                `gsec-scrub: retired brand word in ${file}; review it and add the package to KNOWN in ${__filename}`,
            ),
        );
        out = text;
    }
    this.callback(null, out, scrubMap(map), meta);
};
