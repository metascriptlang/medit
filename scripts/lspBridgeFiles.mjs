import { execFileSync } from "node:child_process";
import { readdirSync, readFileSync, realpathSync, statSync } from "node:fs";
import { resolve, sep } from "node:path";

const LOOPBACK = new Set(["127.0.0.1", "localhost", "[::1]"]);
const FILES_LIMIT = 200000;
const SKIPPED = new Set([".git", "node_modules", "out", "target"]);

export function fromThisMachine(origin) {
	if (origin === undefined) return true;
	try { return LOOPBACK.has(new URL(origin).hostname); } catch { return false; }
}

export function underRoot(root, relative) {
	if (relative === null) return null;
	try {
		const path = realpathSync.native(resolve(root, relative));
		return path.startsWith(root.endsWith(sep) ? root : root + sep) ? path : null;
	} catch {
		return null;
	}
}

export function stampOf(path) {
	if (path === null) return "";
	try {
		const s = statSync(path);
		return `${s.size}:${s.mtimeMs}:${s.ctimeMs}`;
	} catch {
		return "";
	}
}

function walked(dir, prefix, files) {
	for (const entry of readdirSync(dir, { withFileTypes: true })) {
		if (files.length >= FILES_LIMIT) return files;
		const path = prefix + entry.name;
		if (!entry.isDirectory()) files.push(path);
		else if (!SKIPPED.has(entry.name)) walked(resolve(dir, entry.name), `${path}/`, files);
	}
	return files;
}

export function projectFiles(root) {
	try {
		const listed = execFileSync("git", ["ls-files", "-co", "--exclude-standard", "-z"],
			{ cwd: root, maxBuffer: 1 << 30, stdio: ["ignore", "pipe", "ignore"] });
		return listed.toString("utf8").split("\0").filter((p) => p.length > 0).slice(0, FILES_LIMIT);
	} catch {
		return walked(root, "", []).sort();
	}
}

const MAX_RESULT_FILES = 5000;
const MAX_RESULT_HITS = 10000;
const HIT_TEXT_BYTES = 240;
const HIT_LEAD_BYTES = 40;
const BINARY_PROBE_BYTES = 8000;
const BOM = Buffer.from([0xef, 0xbb, 0xbf]);

const isTrail = (b) => (b & 0xc0) === 0x80;
const isWordByte = (b) => b === 0x5f || (b >= 0x30 && b <= 0x39) || (b >= 0x41 && b <= 0x5a) || (b >= 0x61 && b <= 0x7a) || b >= 0x80;
const asciiFolded = (bytes) => bytes.map((b) => (b >= 0x41 && b <= 0x5a ? b + 0x20 : b));
const lowerCased = (bytes) => Buffer.from(bytes.toString("utf8").toLowerCase().replaceAll("ς", "σ"), "utf8");
const sameBoundaries = (a, b) => a.length === b.length && a.every((byte, i) => isTrail(byte) === isTrail(b[i]));

function folded(bytes) {
	const lower = lowerCased(bytes);
	if (sameBoundaries(bytes, lower)) return lower;
	const out = [];
	for (let from = 0, to; from < bytes.length; from = to) {
		const ascii = bytes[from] < 0x80;
		to = from + 1;
		while (to < bytes.length && (ascii ? bytes[to] < 0x80 : isTrail(bytes[to]))) to += 1;
		const own = bytes.subarray(from, to);
		const ownLower = lowerCased(own);
		out.push(ownLower.length === own.length ? ownLower : own);
	}
	return Buffer.concat(out);
}

const foldOf = (needle) => (needle.every((b) => b < 0x80) ? asciiFolded : folded);

export function documentBytes(raw) {
	const body = raw.subarray(0, 3).equals(BOM) ? raw.subarray(3) : raw;
	return body.includes(0x0d) ? Buffer.from(body.toString("latin1").replaceAll("\r\n", "\n"), "latin1") : body;
}

function hitOn(lineNumber, line, from, to) {
	const startOf = (at) => {
		while (at > 0 && isTrail(line[at])) at -= 1;
		return at;
	};
	let indent = 0;
	while (indent < line.length && (line[indent] === 0x20 || line[indent] === 0x09)) indent += 1;
	let textFrom = Math.min(indent, from);
	if (to - textFrom > HIT_TEXT_BYTES) textFrom = startOf(Math.max(textFrom, from - HIT_LEAD_BYTES));
	const textTo = startOf(Math.min(line.length, textFrom + HIT_TEXT_BYTES));
	return { line: lineNumber, from, to, text: line.toString("utf8", textFrom, textTo), textFrom };
}

export function needleOf(text, caseSensitive) {
	const typed = Buffer.from(text, "utf8");
	return caseSensitive ? typed : foldOf(typed)(typed);
}

export function hitsIn(bytes, needle, fold, wholeWord, room) {
	const haystack = fold ? foldOf(needle)(bytes) : bytes;
	const word = (at) => at >= 0 && at < bytes.length && isWordByte(bytes[at]);
	const n = needle.length;
	const hits = [];
	let lineNumber = 0;
	let lineStart = 0;
	let at = haystack.indexOf(needle);
	while (at >= 0) {
		if (wholeWord && ((word(at) && word(at - 1)) || (word(at + n - 1) && word(at + n)))) {
			at = haystack.indexOf(needle, at + 1);
			continue;
		}
		if (hits.length === room) return [hits, true];
		for (let k = bytes.indexOf(0x0a, lineStart); k >= 0 && k < at; k = bytes.indexOf(0x0a, lineStart)) {
			lineNumber += 1;
			lineStart = k + 1;
		}
		let lineEnd = bytes.indexOf(0x0a, lineStart);
		if (lineEnd < 0) lineEnd = bytes.length;
		hits.push(hitOn(lineNumber, bytes.subarray(lineStart, lineEnd), at - lineStart, Math.min(lineEnd, at + n) - lineStart));
		at = haystack.indexOf(needle, at + n);
	}
	return [hits, false];
}

export function searched(root, text, caseSensitive, wholeWord) {
	const needle = needleOf(text, caseSensitive);
	const files = [];
	let matches = 0;
	for (const key of projectFiles(root)) {
		if (files.length === MAX_RESULT_FILES || matches === MAX_RESULT_HITS) return { files, matches, limitReached: true };
		let raw;
		try { raw = readFileSync(resolve(root, key)); } catch { continue; }
		if (raw.subarray(0, BINARY_PROBE_BYTES).includes(0)) continue;
		const [hits, cut] = hitsIn(documentBytes(raw), needle, !caseSensitive, wholeWord, MAX_RESULT_HITS - matches);
		if (hits.length > 0) {
			files.push({ key, hits });
			matches += hits.length;
		}
		if (cut) return { files, matches, limitReached: true };
	}
	return { files, matches, limitReached: false };
}
