import { Document, Edit, TextRange } from "../../model/core/document";
import { TAB_SIZE } from "../../text/clusters";
import { present, withField } from "../protocol/json";
import { Range, positionOf } from "../protocol/position";
import { Requests, documentParams, textEdits } from "../requests";

function formattingOptions(indent: string): string {
	const spaces = indent != "\t";
	return `{"tabSize":${spaces ? indent.byteLength : TAB_SIZE},"insertSpaces":${spaces},"trimTrailingWhitespace":true,`
		+ `"insertFinalNewline":true,"trimFinalNewlines":true}`;
}

// The edits that format the document, or the range of it, offsets as the document is when
// they arrive; `done` gets the server's message instead when it refuses.
export function format(r: Requests, doc: Document, range: TextRange | null, indent: string, done: (edits: Edit[] | null, error: string | null) => void): int32 {
	const whole = range === null;
	if (!r.provides(whole ? "documentFormattingProvider" : "documentRangeFormattingProvider")) { return -1; }
	let params = withField(documentParams(r, doc), "options", formattingOptions(indent));
	if (range !== null) {
		const span: Range = { start: doc.positionOf((range as TextRange).from), end: doc.positionOf((range as TextRange).to) };
		params = withField(params, "range", JSON.stringify<Range>(span));
	}
	const method = whole ? "textDocument/formatting" : "textDocument/rangeFormatting";
	return r.request(doc, method, params, (result: JsonValue, version: int32): void => {
		const edits: Edit[] | null = present(result) ? textEdits(r, doc, version, result) : [];
		if (edits === null) { done(null, "the answer names text no longer kept"); }
		else { done(edits as Edit[], null); }
	}, (message: string): void => { done(null, message); });
}

when (testBuild) {
	import { failure, initialized, reply, serving } from "../testing";

	test "formatting sends the indent options, a range only for a selection, and gives edits or the refusal" {
		const [server, wire, d] = serving("a  =1\n");
		let got: Edit[] = [];
		let error: string | null = null;
		const id = format(server.requests, d, null, "\t", (edits: Edit[] | null, e: string | null): void => {
			if (edits !== null) { got = edits as Edit[]; }
			error = e;
		});
		const sent = wire.last();
		assert sent.includes("\"method\":\"textDocument/formatting\"") && sent.includes("\"tabSize\":4,\"insertSpaces\":false") && !sent.includes("\"range\"");
		const _e = d.splice({ from: 0, to: 0, text: "x" });
		server.receive(reply(id, "[{\"range\":{\"start\":{\"line\":0,\"character\":1},\"end\":{\"line\":0,\"character\":3}},\"newText\":\" \"}]"));
		assert got.length == 1 && got[0].from == 2 && got[0].to == 4 && error === null;
		const part: TextRange = { from: 0, to: 2 };
		assert format(server.requests, d, part, "\t", (edits: Edit[] | null, e: string | null): void => {}) == -1;
		const fid = format(server.requests, d, null, "  ", (edits: Edit[] | null, e: string | null): void => { error = e; });
		assert wire.last().includes("\"tabSize\":2,\"insertSpaces\":true");
		server.receive(failure(fid, "cannot parse"));
		assert error !== null && (error as string) == "cannot parse";
	}

	test "a range format sends the selection's range after the options" {
		const [server, wire] = initialized("{\"textDocumentSync\":2,\"documentRangeFormattingProvider\":true}");
		const d = new Document("a\nb  =1\n");
		server.open(d, "file:///a.ms", "metascript");
		const part: TextRange = { from: 2, to: 4 };
		assert format(server.requests, d, part, "\t", (edits: Edit[] | null, e: string | null): void => {}) > 0;
		const sent = wire.last();
		assert sent.includes("\"method\":\"textDocument/rangeFormatting\"");
		assert sent.includes("\"insertSpaces\":false,\"trimTrailingWhitespace\":true,\"insertFinalNewline\":true,\"trimFinalNewlines\":true},"
			+ "\"range\":{\"start\":{\"line\":1,\"character\":0},\"end\":{\"line\":1,\"character\":2}}}");
	}
}
