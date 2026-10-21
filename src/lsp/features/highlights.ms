import { Bias, Document, TextRange } from "../../model/core/document";
import { Occurrence } from "../../model/assist/occurrences";
import { rangeOf } from "../protocol/position";
import { Requests, positionParams, spanIn } from "../requests";

const WRITE_HIGHLIGHT: int32 = 3;

// The places the symbol at the offset is read or written in this document; `done` gets null
// when the server fails or names text no longer kept.
export function documentHighlight(r: Requests, doc: Document, offset: int32, done: (found: Occurrence[] | null) => void): int32 {
	if (!r.provides("documentHighlightProvider")) { return -1; }
	return r.request(doc, "textDocument/documentHighlight", positionParams(r, doc, offset), (result: JsonValue, version: int32): void => {
		const found: Occurrence[] = [];
		for (let i = 0; i < result.length(); i++) {
			const h = result.at(i);
			const s = spanIn(r, doc, version, rangeOf(h.getDynamicField("range")), Bias.Right, Bias.Left);
			if (s === null) {
				done(null);
				return;
			}
			found.push({ from: (s as TextRange).from, to: (s as TextRange).to, write: h.getDynamicField("kind").asInt32(1) == WRITE_HIGHLIGHT });
		}
		done(found);
	}, (message: string): void => { done(null); });
}

when (testBuild) {
	import { reply, serving } from "../testing";

	test "document highlights come as read or written places, none for a null answer" {
		const [server, wire, d] = serving("ab = ab;\n");
		let found: Occurrence[] | null = null;
		const id = documentHighlight(server.requests, d, 1, (o: Occurrence[] | null): void => { found = o; });
		assert wire.last().includes("\"method\":\"textDocument/documentHighlight\"");
		server.receive(reply(id, "[{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":2}},\"kind\":3},"
			+ "{\"range\":{\"start\":{\"line\":0,\"character\":5},\"end\":{\"line\":0,\"character\":7}}}]"));
		assert found !== null;
		const f = found as Occurrence[];
		assert f.length == 2 && f[0].write && f[0].to == 2 && !f[1].write && f[1].from == 5;
		const nid = documentHighlight(server.requests, d, 1, (o: Occurrence[] | null): void => { found = o; });
		server.receive(reply(nid, "null"));
		assert found !== null && (found as Occurrence[]).length == 0;
	}
}
