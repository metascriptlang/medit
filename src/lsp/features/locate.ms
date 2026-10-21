import { Document, TextRange } from "../../model/core/document";
import { Seek } from "../../model/assist/references";
import { present, withField } from "../protocol/json";
import { Range, rangeOf } from "../protocol/position";
import { Requests, heldSpan, positionParams } from "../requests";

export struct Location {
	uri: string;
	range: Range;
}

export struct Target {
	uri: string;
	range: Range;
	here: TextRange | null;
}

function soughtBy(seek: Seek): [string, string] {
	return match (seek) {
		Seek.References => ["textDocument/references", "referencesProvider"],
		Seek.Definitions => ["textDocument/definition", "definitionProvider"],
		Seek.TypeDefinitions => ["textDocument/typeDefinition", "typeDefinitionProvider"],
		Seek.Implementations => ["textDocument/implementation", "implementationProvider"],
		Seek.Declarations => ["textDocument/declaration", "declarationProvider"],
	};
}

export function locationsOf(result: JsonValue): Location[] {
	const out: Location[] = [];
	const one = (v: JsonValue): void => {
		const target = v.getDynamicField("targetUri").asString();
		if (target.byteLength > 0) {
			out.push({ uri: target, range: rangeOf(v.getDynamicField("targetSelectionRange")) });
			return;
		}
		const uri = v.getDynamicField("uri").asString();
		if (uri.byteLength > 0) { out.push({ uri, range: rangeOf(v.getDynamicField("range")) }); }
	};
	if (result.kind == JsonKind.Array) {
		for (let i = 0; i < result.length(); i++) { one(result.at(i)); }
	} else {
		one(result);
	}
	return out;
}

export function locate(r: Requests, doc: Document, offset: int32, seek: Seek, done: (found: Target[] | null) => void): int32 {
	const [method, provider] = soughtBy(seek);
	if (!r.provides(provider)) { return -1; }
	const at = positionParams(r, doc, offset);
	const params = seek == Seek.References ? withField(at, "context", "{\"includeDeclaration\":true}") : at;
	const seen = r.versions(doc);
	return r.request(doc, method, params, (result: JsonValue, version: int32): void => {
		const found: Target[] = [];
		if (present(result)) {
			for (const l of locationsOf(result)) {
				found.push({ uri: l.uri, range: l.range, here: heldSpan(r, seen, l.uri, l.range) });
			}
		}
		done(found);
	}, (message: string): void => { done(null); });
}

when (testBuild) {
	import { failure, initialized, reply, serving } from "../testing";

	test "locations come from a location, a list, or location links" {
		const one = JSON.parseValue("{\"uri\":\"file:///a\",\"range\":{\"start\":{\"line\":1,\"character\":2},\"end\":{\"line\":1,\"character\":4}}}");
		if (one.ok) {
			const found = locationsOf(one.value);
			assert found.length == 1 && found[0].uri == "file:///a" && found[0].range.start.character == 2;
		}
		const links = JSON.parseValue("[{\"targetUri\":\"file:///b\",\"targetRange\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":9,\"character\":0}},\"targetSelectionRange\":{\"start\":{\"line\":3,\"character\":1},\"end\":{\"line\":3,\"character\":5}}}]");
		if (links.ok) {
			const found = locationsOf(links.value);
			assert found.length == 1 && found[0].uri == "file:///b" && found[0].range.start.line == 3;
		}
	}

	test "references include the declaration and place this document's in it" {
		const [server, wire, d] = serving("ab = ab;\n");
		let found: Target[] | null = null;
		const id = locate(server.requests, d, 1, Seek.References, (t: Target[] | null): void => { found = t; });
		const sent = wire.last();
		assert sent.includes("\"method\":\"textDocument/references\"") && sent.includes("\"includeDeclaration\":true");
		server.receive(reply(id, "[{\"uri\":\"file:///a.ms\",\"range\":{\"start\":{\"line\":0,\"character\":5},\"end\":{\"line\":0,\"character\":7}}},"
			+ "{\"uri\":\"file:///b.ms\",\"range\":{\"start\":{\"line\":2,\"character\":1},\"end\":{\"line\":2,\"character\":3}}}]"));
		assert found !== null;
		const f = found as Target[];
		assert f.length == 2 && f[0].here !== null && (f[0].here as TextRange).from == 5 && f[1].here === null;
		const nid = locate(server.requests, d, 1, Seek.References, (t: Target[] | null): void => { found = t; });
		server.receive(reply(nid, "null"));
		assert found !== null && (found as Target[]).length == 0;
	}

	test "a type definition, implementation or declaration is asked only of a server that offers it" {
		const [server, wire] = initialized("{\"textDocumentSync\":2,\"typeDefinitionProvider\":true,\"implementationProvider\":{},\"declarationProvider\":false}");
		const d = new Document("ab = ab;\n");
		server.open(d, "file:///a.ms", "metascript");
		let found: Target[] | null = null;
		const keep = (t: Target[] | null): void => { found = t; };
		assert locate(server.requests, d, 1, Seek.Declarations, keep) == -1 && locate(server.requests, d, 1, Seek.Definitions, keep) == -1;
		const id = locate(server.requests, d, 6, Seek.TypeDefinitions, keep);
		const sent = wire.last();
		assert sent.includes("\"method\":\"textDocument/typeDefinition\"") && sent.includes("\"character\":6") && !sent.includes("context");
		server.receive(reply(id, "[{\"targetUri\":\"file:///a.ms\",\"targetRange\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":8}},"
			+ "\"targetSelectionRange\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":2}}}]"));
		const f = found as Target[];
		assert f.length == 1 && f[0].here !== null && (f[0].here as TextRange).to == 2;
		const iid = locate(server.requests, d, 1, Seek.Implementations, keep);
		assert wire.last().includes("\"method\":\"textDocument/implementation\"");
		server.receive(failure(iid, "no"));
		assert found === null;
	}
}
