import { Bias, Document, TextRange } from "../../model/core/document";
import { OutlineItem } from "../../model/assist/outline";
import { ProjectSymbol } from "../../model/assist/projectSymbols";
import { present, quoted } from "../protocol/json";
import { Position, rangeOf } from "../protocol/position";
import { sameFile } from "../protocol/uri";
import { Requests, documentParams, spanIn } from "../requests";

function inDocumentOrder(found: OutlineItem[], flat: boolean): OutlineItem[] {
	const sorted = found.slice(0);
	sorted.sort((a: OutlineItem, b: OutlineItem) => a.from != b.from ? a.from - b.from : a.depth != b.depth ? a.depth - b.depth : b.to - a.to);
	if (!flat) { return sorted; }
	const open: int32[] = [];
	return sorted.map((s: OutlineItem): OutlineItem => {
		while (open.length > 0 && open[open.length - 1] <= s.from) { open.pop(); }
		const depth = open.length as int32;
		open.push(s.to);
		return { ...s, depth };
	});
}

export function documentSymbols(r: Requests, doc: Document, done: (found: OutlineItem[] | null) => void): int32 {
	if (!r.provides("documentSymbolProvider")) { return -1; }
	return r.request(doc, "textDocument/documentSymbol", documentParams(r, doc), (result: JsonValue, version: int32): void => {
		const found: OutlineItem[] = [];
		let flat = false;
		const walk = (list: JsonValue, depth: int32): boolean => {
			for (let i = 0; i < list.length(); i++) {
				const s = list.at(i);
				const location = s.getDynamicField("location");
				flat = flat || present(location);
				if (present(location) && !sameFile(location.getDynamicField("uri").asString(), r.uriOf(doc))) { continue; }
				const range = rangeOf(present(location) ? location.getDynamicField("range") : s.getDynamicField("range"));
				const span = spanIn(r, doc, version, range, Bias.Right, Bias.Left);
				if (span === null) { return false; }
				found.push({
					name: s.getDynamicField("name").asString(),
					kind: s.getDynamicField("kind").asInt32(0),
					depth,
					from: (span as TextRange).from,
					to: (span as TextRange).to,
				});
				const children = s.getDynamicField("children");
				if (present(children) && !walk(children, depth + 1)) { return false; }
			}
			return true;
		};
		if (present(result) && !walk(result, 0)) {
			done(null);
			return;
		}
		done(inDocumentOrder(found, flat));
	}, (message: string): void => { done(null); });
}

export function workspaceSymbols(r: Requests, query: string, done: (found: ProjectSymbol[] | null) => void): int32 {
	if (!r.provides("workspaceSymbolProvider")) { return -1; }
	return r.requestWorkspace("workspace/symbol", `{"query":${quoted(query)}}`, (list: JsonValue): void => {
		const found: ProjectSymbol[] = [];
		for (let i = 0; present(list) && i < list.length(); i++) {
			const s = list.at(i);
			const location = s.getDynamicField("location");
			const uri = location.getDynamicField("uri").asString();
			if (uri.byteLength == 0) { continue; }
			const range = location.getDynamicField("range");
			const start: Position = present(range) ? rangeOf(range).start : { line: 0, character: 0 };
			found.push({
				name: s.getDynamicField("name").asString(),
				kind: s.getDynamicField("kind").asInt32(0),
				container: s.getDynamicField("containerName").asString(),
				uri,
				line: start.line,
				character: start.character,
			});
		}
		done(found);
	}, (message: string): void => { done(null); });
}

when (testBuild) {
	import { initialized, reply, serving } from "../testing";

	test "workspace symbols are asked with the text sent first, and come with their places" {
		const [server, wire] = initialized("{\"textDocumentSync\":2,\"workspaceSymbolProvider\":true}");
		const d = new Document("ab\n");
		server.open(d, "file:///a.ms", "metascript");
		const _e = d.splice({ from: 0, to: 0, text: "x" });
		let symbols: ProjectSymbol[] | null = null;
		const id = workspaceSymbols(server.requests, "ab", (s: ProjectSymbol[] | null): void => { symbols = s; });
		const n = wire.sent.length;
		assert wire.sent[n - 2].includes("textDocument/didChange") && wire.sent[n - 1].includes("\"method\":\"workspace/symbol\"");
		assert wire.last().includes("\"query\":\"ab\"");
		server.receive(reply(id, "[{\"name\":\"ab\",\"kind\":13,\"containerName\":\"m\",\"location\":{\"uri\":\"file:///b.ms\","
			+ "\"range\":{\"start\":{\"line\":2,\"character\":3},\"end\":{\"line\":2,\"character\":5}}}},"
			+ "{\"name\":\"C\",\"kind\":5,\"location\":{\"uri\":\"file:///c.ms\"}},{\"name\":\"lost\",\"kind\":5}]"));
		const s = symbols as ProjectSymbol[];
		assert s.length == 2 && s[0].name == "ab" && s[0].kind == 13 && s[0].container == "m" && s[0].uri == "file:///b.ms";
		assert s[0].line == 2 && s[0].character == 3 && s[1].container == "" && s[1].line == 0 && s[1].character == 0;
		const nid = workspaceSymbols(server.requests, "", (x: ProjectSymbol[] | null): void => { symbols = x; });
		server.receive(reply(nid, "null"));
		assert symbols !== null && (symbols as ProjectSymbol[]).length == 0;
	}

	test "workspace symbols are not asked of a server that does not offer them" {
		const [server, wire, d] = serving("ab\n");
		const before = wire.sent.length;
		assert workspaceSymbols(server.requests, "ab", (s: ProjectSymbol[] | null): void => {}) == -1;
		assert wire.sent.length == before;
	}

	test "document symbols come nested by their children, or flat by which range holds which" {
		const [server, wire, d] = serving("class A {\n\tf() {}\n}\nlet b;\n");
		let found: OutlineItem[] | null = null;
		const id = documentSymbols(server.requests, d, (s: OutlineItem[] | null): void => { found = s; });
		assert wire.last().includes("\"method\":\"textDocument/documentSymbol\"");
		server.receive(reply(id, "[{\"name\":\"b\",\"kind\":13,\"range\":{\"start\":{\"line\":3,\"character\":4},\"end\":{\"line\":3,\"character\":5}}},"
			+ "{\"name\":\"A\",\"kind\":5,\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":2,\"character\":1}},"
			+ "\"children\":[{\"name\":\"f\",\"kind\":6,\"range\":{\"start\":{\"line\":1,\"character\":1},\"end\":{\"line\":1,\"character\":7}}}]}]"));
		const nested = found as OutlineItem[];
		assert nested.length == 3 && nested[0].name == "A" && nested[0].to == 19;
		assert nested[1].name == "f" && nested[1].depth == 1 && nested[1].from == 11 && nested[2].name == "b" && nested[2].from == 24;
		const fid = documentSymbols(server.requests, d, (s: OutlineItem[] | null): void => { found = s; });
		server.receive(reply(fid, "[{\"name\":\"f\",\"kind\":6,\"location\":{\"uri\":\"file:///a.ms\",\"range\":{\"start\":{\"line\":1,\"character\":1},\"end\":{\"line\":1,\"character\":7}}}},"
			+ "{\"name\":\"g\",\"kind\":12,\"location\":{\"uri\":\"file:///b.ms\",\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":1}}}},"
			+ "{\"name\":\"A\",\"kind\":5,\"location\":{\"uri\":\"file:///a.ms\",\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":2,\"character\":1}}}}]"));
		const flat = found as OutlineItem[];
		assert flat.length == 2 && flat[0].name == "A" && flat[0].depth == 0 && flat[1].name == "f" && flat[1].depth == 1;
		const nid = documentSymbols(server.requests, d, (s: OutlineItem[] | null): void => { found = s; });
		server.receive(reply(nid, "null"));
		assert found !== null && (found as OutlineItem[]).length == 0;
	}
}
