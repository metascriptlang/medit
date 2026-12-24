import { Bias, Document, Edit, TextRange } from "../model/core/document";
import { refined } from "../model/editing/patch";
import { DocumentSync } from "./sync";
import { Position, Range, positionOf, rangeOf } from "./protocol/position";
import { quoted } from "./protocol/json";

export class Opened {
	readonly doc: Document;
	readonly sync: DocumentSync;
	apply: (edits: Edit[], others: int32) => string | null;

	constructor(doc: Document, sync: DocumentSync) {
		this.doc = doc;
		this.sync = sync;
		this.apply = (edits: Edit[], others: int32): string | null => `nothing applies edits to ${sync.uri}`;
	}
}

export type Seen = Array<[Opened, int32]>;
export type Answered = (result: JsonValue, version: int32) => void;
export type Refused = (message: string) => void;
export type EditsDone = (edits: Edit[] | null, others: int32, error: string | null) => void;

// What a feature asks of the server. `request` answers with the version of the document the
// server saw, and gives -1 when the server is not ready or the document is not open.
export interface Requests {
	ready: () => boolean;
	isOpen: (doc: Document) => boolean;
	provides: (capability: string) => boolean;
	option: (provider: string, field: string) => boolean;
	triggers: (provider: string, field: string) => string[];
	uriOf: (doc: Document) => string;
	request: (doc: Document, method: string, params: string, done: Answered, refused: Refused) => int32;
	requestWorkspace: (method: string, params: string, done: (result: JsonValue) => void, refused: Refused) => int32;
	keeps: (doc: Document, version: int32) => boolean;
	offsetAt: (doc: Document, version: int32 | null, p: Position, bias: Bias) => int32 | null;
	versions: (doc: Document | null) => Seen;
	held: (seen: Seen, uri: string) => int32;
	workspaceEdit: (asked: Document | null, seen: Seen, edit: JsonValue, done: EditsDone) => void;
}

struct TextDocumentId {
	uri: string;
}

struct PositionParams {
	textDocument: TextDocumentId;
	position: Position;
}

export function positionParams(r: Requests, doc: Document, offset: int32): string {
	const params: PositionParams = { textDocument: { uri: r.uriOf(doc) }, position: doc.positionOf(offset) };
	return JSON.stringify<PositionParams>(params);
}

export function documentParams(r: Requests, doc: Document): string {
	return `{"textDocument":{"uri":${quoted(r.uriOf(doc))}}}`;
}

export function spanIn(r: Requests, doc: Document, version: int32, range: Range, first: Bias, last: Bias): TextRange | null {
	const from = r.offsetAt(doc, version, range.start, first);
	const to = r.offsetAt(doc, version, range.end, last);
	if (from === null || to === null) { return null; }
	return { from: from as int32, to: Math.max(from as int32, to as int32) };
}

export function heldSpan(r: Requests, seen: Seen, uri: string, range: Range): TextRange | null {
	const i = r.held(seen, uri);
	return i < 0 ? null : spanIn(r, seen[i][0].doc, seen[i][1], range, Bias.Right, Bias.Left);
}

export function textEdits(r: Requests, doc: Document, version: int32, list: JsonValue): Edit[] | null {
	const out: Edit[] = [];
	for (let i = 0; i < list.length(); i++) {
		const e = list.at(i);
		const s = spanIn(r, doc, version, rangeOf(e.getDynamicField("range")), Bias.Left, Bias.Right);
		if (s === null) { return null; }
		out.push({ from: (s as TextRange).from, to: (s as TextRange).to, text: e.getDynamicField("newText").asString().split("\r\n").join("\n") });
	}
	return refined(doc, out);
}

when (testBuild) {
	import { offsetOf } from "./protocol/position";

	function fakeRequests(version: int32): Requests {
		return {
			ready: (): boolean => true,
			isOpen: (doc: Document): boolean => true,
			provides: (capability: string): boolean => true,
			option: (provider: string, field: string): boolean => false,
			triggers: (provider: string, field: string): string[] => [],
			uriOf: (doc: Document): string => "file:///c%3A/a \"b\".ms",
			request: (
				doc: Document,
				method: string,
				params: string,
				done: Answered,
				refused: Refused,
			): int32 => -1,
			requestWorkspace: (
				method: string,
				params: string,
				done: (result: JsonValue) => void,
				refused: Refused,
			): int32 => -1,
			keeps: (doc: Document, v: int32): boolean => v == version,
			offsetAt: (doc: Document, v: int32 | null, p: Position, bias: Bias): int32 | null =>
				v === null || v == version ? doc.offsetOf(p) : null,
			versions: (doc: Document | null): Seen => [],
			held: (seen: Seen, uri: string): int32 => {
				for (let i = 0; i < (seen.length as int32); i++) {
					if (seen[i][0].sync.uri == uri) { return i; }
				}
				return -1;
			},
			workspaceEdit: (
				asked: Document | null,
				seen: Seen,
				edit: JsonValue,
				done: EditsDone,
			): void => {},
		};
	}

	function listOf(text: string): JsonValue {
		const r = JSON.parseValue(text);
		return r.ok ? r.value : jsonNull();
	}

	test "position params count the character in UTF-16 and document params quote the uri" {
		const d = new Document("x\naé😀b");
		const r = fakeRequests(0);
		const document = "{\"textDocument\":{\"uri\":\"file:///c%3A/a \\\"b\\\".ms\"}";
		assert positionParams(r, d, 9) == document + ",\"position\":{\"line\":1,\"character\":4}}";
		assert documentParams(r, d) == document + "}";
	}

	test "edits land in order with LF breaks, a reversed range inserts, a lost version drops all" {
		const d = new Document("ab\ncd");
		const at = (line: int32, column: int32): string => `{"line":${line},"character":${column}}`;
		const list = listOf("["
			+ `{"range":{"start":${at(1, 0)},"end":${at(1, 1)}},"newText":"X\\r\\nY"},`
			+ `{"range":{"start":${at(0, 2)},"end":${at(0, 1)}},"newText":"!"}]`);
		const edits = textEdits(fakeRequests(0), d, 0, list);
		assert edits !== null;
		if (edits !== null) {
			const all = edits as Edit[];
			assert all.length == 2;
			assert all[0].from == 2 && all[0].to == 2 && all[0].text == "!";
			assert all[1].from == 3 && all[1].to == 4 && all[1].text == "X\nY";
		}
		assert textEdits(fakeRequests(1), d, 0, list) === null;
	}
}
