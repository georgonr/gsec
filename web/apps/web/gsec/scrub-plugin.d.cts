// GSEC: types for scrub-plugin.cjs (used from webpack.config.ts)
import type { Compiler } from "webpack";

export declare class GsecScrubPlugin {
    public apply(compiler: Compiler): void;
}
export declare function fixMappings(mappings: string): string;
export declare function decodeVlq(seg: string): number[];
export declare function encodeVlq(nums: number[]): string;
