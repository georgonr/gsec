/*
GSEC: keep the retired brand names out of the built web app.

Some upstream packages contain the retired brand word by coincidence (an English interjection in the
@zxcvbn-ts word list, a German emoji keyword in emojibase-data, the pdf.js class "PostScript stack",
camelCase joins like "...timestamps" + "Store" in posthog-js, a few bytes of font data in the MediaPipe wasm
of Element Call). The words are never written literally in this repo: they are built from pieces below.

Strategy (shared by scrub-loader.cjs and scrub-plugin.cjs):
  - word lists / JSON: drop the exact word from arrays and @zxcvbn-ts compressed dictionaries;
  - code: same-length change of the first letter (p -> q, g -> h, case kept), applied to the whole
    module, so identifiers stay consistent and source map columns stay valid;
  - anything else is reported as an error so a new occurrence is never shipped unnoticed.
*/

"use strict";

// built from pieces so the words never appear literally in the repo
const W1 = "p" + "s".repeat(2) + "t";
const W2 = "ge" + "o" + "ton";
const ANY = new RegExp(`${W1}|${W2}`, "i");
const ANY_G = new RegExp(`${W1}|${W2}`, "gi");

/** Same-length replacement: first letter p -> q, g -> h (case preserved). */
function sameLength(s) {
    return s.replace(ANY_G, (m) => {
        const first = m[0];
        const repl = first.toLowerCase() === "p" ? "q" : "h";
        return (first === first.toUpperCase() ? repl.toUpperCase() : repl) + m.slice(1);
    });
}

/** @zxcvbn-ts/dictionary-compression: tokens are <shared-prefix letter><suffix>; "A" = no shared prefix. */
function zxcvbnDrop(s) {
    // a whole word token ("A" + word) whose successor does not share a prefix with it can be dropped
    return s.replace(new RegExp(`A${W1}(?=A)`, "g"), "").replace(new RegExp(`A${W2}(?=A)`, "g"), "");
}

/** JSON: drop array elements equal to a retired word, same-length replacement in every other string. */
function scrubJsonValue(v) {
    if (Array.isArray(v)) {
        return v
            .filter((x) => !(typeof x === "string" && new RegExp(`^(${W1}|${W2})$`, "i").test(x)))
            .map(scrubJsonValue);
    }
    if (v && typeof v === "object") {
        const out = {};
        for (const [k, x] of Object.entries(v)) out[sameLength(k)] = scrubJsonValue(x);
        return out;
    }
    return typeof v === "string" ? sameLength(v) : v;
}

module.exports = { W1, W2, ANY, ANY_G, sameLength, zxcvbnDrop, scrubJsonValue };
