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
