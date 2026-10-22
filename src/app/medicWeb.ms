import { NeonNode } from "../../../neon/src/render/node";
import { runCanvas, CanvasOptions, canvasOptions } from "../../../neon/src/platform/sokol/canvas";
import { exit } from "std/process";
import { Clip } from "../commands/index";
import { Link } from "../lsp/session";
import { Query } from "../model/navigation/find";
import { App } from "./app";
import { Platform } from "./platform";
import { Bridge, Reply, bridgeDisk, listingOf } from "./files/bridgeFiles";
import { SAMPLE_PATH, sampleDisk } from "./files/sampleDisk";
import { queryParam, requestFile, requestFiles, requestSearch, requestStamps } from "./lsp/socketWeb";
import { socketLink } from "./lsp/socketLink";

const FONT_PATH = "assets/JetBrainsMonoNL-Regular.ttf";

function fail(message: string): never {
	console.log(`medic: ${message}`);
	exit(1);
}

function warn(message: string): void {
	console.log(`medic: ${message}`);
}

let held = "";
const appClip: Clip = {
	write: (text: string): void => { held = text; },
	read: (done: (text: string) => void): void => { done(held); },
};

function socketBridge(base: string): Bridge {
	const replied = (status: int32, text: string): Reply => ({ status, text });
	return {
		file: (method: string, path: string, body: string): Reply => {
			const r = requestFile(method, base, path, body);
			return replied(r.status, r.text);
		},
		files: (): Reply => {
			const r = requestFiles(base);
			return replied(r.status, r.text);
		},
		search: (q: Query): Reply => {
			const r = requestSearch(base, q.text, q.caseSensitive, q.wholeWord);
			return replied(r.status, r.text);
		},
		stamps: (keys: string[]): Reply => {
			const r = requestStamps(base, keys);
			return replied(r.status, r.text);
		},
	};
}

const lsp = queryParam("lsp");
const file = queryParam("file");
const bridge = socketBridge(lsp.byteLength == 0 ? "" : `http${lsp.byteSlice(2, lsp.byteLength)}`);
let rootUri: string | null = null;
if (lsp.byteLength > 0) {
	const listing = listingOf(bridge.files());
	if (listing.ok) { rootUri = listing.value.rootUri; } else { warn(listing.error); }
}
if (file.byteLength > 0 && rootUri === null) { fail(`?file=${file} needs ?lsp=, a bridge started with --root`); }
const platform: Platform = {
	disk: rootUri === null ? sampleDisk() : bridgeDisk(bridge, rootUri as string, warn),
	clip: appClip,
	fail,
	link: lsp.byteLength == 0 ? null : (command: string): Link | null => socketLink(lsp),
	rootUri,
	processId: null,
};
const first: string | null = rootUri === null ? SAMPLE_PATH : file.byteLength > 0 ? file : null;
const opts: CanvasOptions = { ...canvasOptions(960, 640), font: FONT_PATH };
exit(runCanvas(opts, (): NeonNode => App(platform, first)));
