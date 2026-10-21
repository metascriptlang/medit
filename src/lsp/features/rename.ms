import { Bias, Document, TextRange } from "../../model/core/document";
import { wordAround } from "../../model/core/motion";
import { present, quoted, withField } from "../protocol/json";
import { rangeOf } from "../protocol/position";
import { EditsDone, Requests, positionParams, spanIn } from "../requests";

export function prepares(r: Requests): boolean { return r.option("renameProvider", "prepareProvider"); }

export function prepareRename(r: Requests, doc: Document, offset: int32, done: (range: TextRange | null, error: string | null) => void): int32 {
	if (!prepares(r)) { return -1; }
	const asked = doc.version();
	return r.request(doc, "textDocument/prepareRename", positionParams(r, doc, offset), (result: JsonValue, version: int32): void => {
		if (!present(result)) {
			done(null, null);
			return;
		}
		if (result.getDynamicField("defaultBehavior").asBoolean(false)) {
			const here = doc.offsetSince(asked, offset, Bias.Right);
			const word: [int32, int32] = here === null ? [0, 0] : wordAround(doc, here as int32);
			done(word[0] == word[1] ? null : { from: word[0], to: word[1] }, null);
			return;
		}
		const range = result.getDynamicField("range");
		const s = spanIn(r, doc, version, rangeOf(present(range) ? range : result), Bias.Right, Bias.Left);
		if (s === null) { done(null, "the answer names text no longer kept"); }
		else { done(s, null); }
	}, (message: string): void => { done(null, message); });
}

export function rename(r: Requests, doc: Document, offset: int32, name: string, done: EditsDone): int32 {
	if (!r.provides("renameProvider")) { return -1; }
	const params = withField(positionParams(r, doc, offset), "newName", quoted(name));
	const seen = r.versions(doc);
	return r.request(doc, "textDocument/rename", params, (result: JsonValue, version: int32): void => {
		r.workspaceEdit(doc, seen, result, done);
	}, (message: string): void => { done(null, 0, message); });
}

when (testBuild) {
	import { Edit } from "../../model/core/document";
	import { Away } from "../workspaceEdit";
	import { reply, serving } from "../testing";

	test "a prepared rename gives the range, the word for the default behaviour, or nothing" {
		const [server, wire, d] = serving("let abc = 1;\n");
		let got: TextRange | null = null;
		let error: string | null = null;
		const keep = (range: TextRange | null, e: string | null): void => {
			got = range;
			error = e;
		};
		assert prepares(server.requests);
		const id = prepareRename(server.requests, d, 5, keep);
		assert wire.last().includes("\"method\":\"textDocument/prepareRename\"");
		server.receive(reply(id, "{\"range\":{\"start\":{\"line\":0,\"character\":4},\"end\":{\"line\":0,\"character\":7}},\"placeholder\":\"abc\"}"));
		assert got !== null && (got as TextRange).from == 4 && (got as TextRange).to == 7;
		const did = prepareRename(server.requests, d, 5, keep);
		server.receive(reply(did, "{\"defaultBehavior\":true}"));
		assert got !== null && (got as TextRange).from == 4 && (got as TextRange).to == 7;
		const nid = prepareRename(server.requests, d, 3, keep);
		server.receive(reply(nid, "null"));
		assert got === null && error === null;
	}

	test "a rename gives this document's edits and hands the files not open to the workspace, which may refuse" {
		const [server, wire, d] = serving("ab = ab;\n");
		let got: Edit[] = [];
		let others = -1;
		let error: string | null = null;
		const keep = (edits: Edit[] | null, n: int32, e: string | null): void => {
			if (edits !== null) { got = edits as Edit[]; }
			others = n;
			error = e;
		};
		const id = rename(server.requests, d, 1, "cd", keep);
		const sent = wire.last();
		assert sent.includes("\"method\":\"textDocument/rename\"") && sent.includes("\"newName\":\"cd\"");
		const edit = (from: int32, to: int32): string =>
			`{"range":{"start":{"line":0,"character":${from}},"end":{"line":0,"character":${to}}},"newText":"cd"}`;
		const answer = `{"changes":{"file:///b.ms":[${edit(0, 2)}],"file:///a.ms":[${edit(0, 2)},${edit(5, 7)}],"file:///c.ms":[]}}`;
		server.receive(reply(id, answer));
		assert got.length == 0 && error == "the edit changes 1 file that is not open";
		const handed: string[] = [];
		server.editsElsewhere((files: Away[]): string | null => {
			for (const f of files) { handed.push(f.uri); }
			return null;
		});
		const again = rename(server.requests, d, 1, "cd", keep);
		server.receive(reply(again, answer));
		assert got.length == 2 && got[1].from == 5 && got[1].text == "cd" && others == 1 && error === null;
		assert handed.length == 1 && handed[0] == "file:///b.ms";
		const did = rename(server.requests, d, 1, "cd", keep);
		server.receive(reply(did, "{\"documentChanges\":[]}"));
		assert error !== null;
	}
}
