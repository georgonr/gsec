/*
GSEC: last line of defence for the retired brand words in the built web app (see scrub-common.cjs).

At the end of the asset pipeline every emitted asset (bundles, source maps, CSS, HTML, JSON, copied files,
wasm) is searched case-insensitively:
  - source maps: sourcesContent / names / sources get the same-length replacement; a "mappings" segment that
    happens to spell a word in base64-VLQ is dropped (the generated position just maps to the previous one);
  - wasm copied from Element Call: a match inside printable data (font stroke tables) gets its first byte
    changed (same length, never in code);
  - JS/CSS/HTML/JSON text: nothing is changed here (the loader already did it); any remaining match fails the build.
*/

"use strict";

const { ANY, ANY_G, sameLength } = require("./scrub-common.cjs");

const B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
const B64I = Object.fromEntries([...B64].map((c, i) => [c, i]));

function decodeVlq(seg) {
    const out = [];
    let v = 0;
    let shift = 0;
    for (const c of seg) {
        const d = B64I[c];
        v += (d & 31) << shift;
        if (d & 32) {
            shift += 5;
        } else {
            out.push(v & 1 ? -(v >>> 1) : v >>> 1);
            v = 0;
            shift = 0;
        }
    }
    return out;
}

function encodeVlq(nums) {
    let s = "";
    for (const n of nums) {
        let v = n < 0 ? (-n << 1) | 1 : n << 1;
        do {
            let d = v & 31;
            v >>>= 5;
            if (v > 0) d |= 32;
            s += B64[d];
        } while (v > 0);
    }
    return s;
}

/** Decode mappings to absolute values, drop segments that spell a word, re-encode (repeat until clean). */
function fixMappings(mappings) {
    for (let round = 0; round < 20 && ANY.test(mappings); round++) {
        const state = [0, 0, 0, 0]; // source, origLine, origCol, name (absolute, carried across lines)
        const lines = mappings.split(";").map((line) => {
            let col = 0;
            return line
                .split(",")
                .filter((s) => s.length > 0)
                .map((seg) => {
                    const d = decodeVlq(seg);
                    col += d[0];
                    const abs = [col];
                    for (let i = 1; i < d.length; i++) {
                        state[i - 1] += d[i];
                        abs.push(state[i - 1]);
                    }
                    return { seg, abs };
                });
        });
        // drop the offending segments (keep at least the first segment of a line)
        for (const line of lines) {
            for (let i = line.length - 1; i >= 0; i--) {
                if (ANY.test(line[i].seg) || (i + 1 < line.length && ANY.test(line[i].seg + "," + line[i + 1].seg))) {
                    line.splice(i, 1);
                }
            }
        }
        const prev = [0, 0, 0, 0];
        mappings = lines
            .map((line) => {
                let pcol = 0;
                return line
                    .map(({ abs }) => {
                        const rel = [abs[0] - pcol];
                        pcol = abs[0];
                        for (let i = 1; i < abs.length; i++) {
                            rel.push(abs[i] - prev[i - 1]);
                            prev[i - 1] = abs[i];
                        }
                        return encodeVlq(rel);
                    })
                    .join(",");
            })
            .join(";");
    }
    return mappings;
}

function fixMap(text) {
    const m = JSON.parse(text);
    if (Array.isArray(m.sourcesContent)) m.sourcesContent = m.sourcesContent.map((s) => (s ? sameLength(s) : s));
    if (Array.isArray(m.names)) m.names = m.names.map(sameLength);
    if (Array.isArray(m.sources)) m.sources = m.sources.map(sameLength);
    if (typeof m.file === "string") m.file = sameLength(m.file);
    if (typeof m.mappings === "string") m.mappings = fixMappings(m.mappings);
    return JSON.stringify(m);
}

/** wasm: change the first byte of a match only inside printable ASCII data (>= 8 printable bytes around it). */
function fixWasm(buf) {
    const out = Buffer.from(buf);
    const s = out.toString("latin1");
    const printable = (i) => i >= 0 && i < out.length && out[i] >= 0x20 && out[i] < 0x7f;
    for (const m of s.matchAll(ANY_G)) {
        for (let i = m.index - 8; i < m.index + m[0].length + 8; i++) {
            if (!printable(i)) return null;
        }
        out[m.index] += 1; // p -> q, g -> h (same for upper case)
    }
    return out;
}

class GsecScrubPlugin {
    apply(compiler) {
        const { Compilation, sources } = compiler.webpack;
        compiler.hooks.thisCompilation.tap("GsecScrubPlugin", (compilation) => {
            compilation.hooks.processAssets.tap(
                { name: "GsecScrubPlugin", stage: Compilation.PROCESS_ASSETS_STAGE_REPORT },
                (assets) => {
                    for (const name of Object.keys(assets)) {
                        const buf = compilation.getAsset(name).source.buffer();
                        if (ANY.test(name)) {
                            compilation.errors.push(new Error(`gsec-scrub: retired brand word in asset name ${name}`));
                        }
                        if (!ANY.test(buf.toString("latin1"))) continue;
                        let fixed = null;
                        if (name.endsWith(".map")) {
                            fixed = Buffer.from(fixMap(buf.toString("utf8")), "utf8");
                        } else if (name.endsWith(".wasm") && name.startsWith("widgets/element-call/")) {
                            fixed = fixWasm(buf);
                        }
                        if (fixed && !ANY.test(fixed.toString("latin1"))) {
                            compilation.updateAsset(name, new sources.RawSource(fixed));
                            console.log(`gsec-scrub: cleaned ${name}`);
                            continue;
                        }
                        const ctx = buf.toString("latin1").match(new RegExp(`.{0,40}(${ANY.source}).{0,40}`, "i"));
                        compilation.errors.push(
                            new Error(`gsec-scrub: retired brand word in ${name}: ${JSON.stringify(ctx?.[0])}`),
                        );
                    }
                },
            );
        });
    }
}

module.exports = { GsecScrubPlugin, fixMappings, decodeVlq, encodeVlq };
