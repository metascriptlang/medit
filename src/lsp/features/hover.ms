import { Bias, Document, TextRange } from "../../model/core/document";
import { hoverText } from "../protocol/markup";
import { rangeOf } from "../protocol/position";
import { Requests, positionParams, spanIn } from "../requests";

export function hover(r: Requests, doc: Document, offset: int32, done: (text: string, over: TextRange | null) => void): int32 {
	if (!r.provides("hoverProvider")) { return -1; }
	return r.request(doc, "textDocument/hover", positionParams(r, doc, offset), (result: JsonValue, version: int32): void => {
		if (result.kind == JsonKind.Null) {
			done("", null);
			return;
		}
		const range = result.getDynamicField("range");
		const text = hoverText(result.getDynamicField("contents"));
		done(text, range.kind == JsonKind.Null ? null : spanIn(r, doc, version, rangeOf(range), Bias.Right, Bias.Left));
	}, (message: string): void => {});
}

when (testBuild) {
	import { reply, serving } from "../testing";

	test "a hover gives its text and the range it covers as the text is now, or nothing for a null answer" {
		const [server, wire, d] = serving("let x = 1;\n");
		let shown = "?";
		let over: TextRange | null = null;
		const id = hover(server.requests, d, 4, (text: string, s: TextRange | null): void => {
			shown = text;
			over = s;
		});
		assert wire.last().includes("\"method\":\"textDocument/hover\"") && wire.last().includes("\"character\":4");
		const _e = d.splice({ from: 0, to: 0, text: "  " });
		server.receive(reply(id, "{\"contents\":{\"kind\":\"markdown\",\"value\":\"x: int32\"},"
			+ "\"range\":{\"start\":{\"line\":0,\"character\":4},\"end\":{\"line\":0,\"character\":5}}}"));
		assert shown == "x: int32" && over !== null && (over as TextRange).from == 6 && (over as TextRange).to == 7;
		const nid = hover(server.requests, d, 4, (text: string, s: TextRange | null): void => {
			shown = text;
			over = s;
		});
		server.receive(reply(nid, "null"));
		assert shown == "" && over === null;
	}
}
