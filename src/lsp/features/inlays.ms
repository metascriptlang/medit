import { Bias, Document } from "../../model/core/document";
import { Inlay } from "../../model/assist/inlays";
import { withField } from "../protocol/json";
import { Range, positionFrom, positionOf } from "../protocol/position";
import { Requests, documentParams } from "../requests";

const PARAMETER_HINT: int32 = 2;

function labelOf(label: JsonValue): string {
	if (label.kind != JsonKind.Array) { return label.asString().split("\n").join(" "); }
	let text = "";
	for (let i = 0; i < label.length(); i++) { text += label.at(i).getDynamicField("value").asString(); }
	return text.split("\n").join(" ");
}

export function inlayHints(r: Requests, doc: Document, from: int32, to: int32, done: (found: Inlay[] | null) => void): int32 {
	if (!r.provides("inlayHintProvider")) { return -1; }
	const range: Range = { start: doc.positionOf(from), end: doc.positionOf(to) };
	const params = withField(documentParams(r, doc), "range", JSON.stringify<Range>(range));
	return r.request(doc, "textDocument/inlayHint", params, (result: JsonValue, version: int32): void => {
		if (!r.isOpen(doc)) {
			done(null);
			return;
		}
		const found: Inlay[] = [];
		for (let i = 0; i < result.length(); i++) {
			const h = result.at(i);
			const bias = h.getDynamicField("kind").asInt32(0) == PARAMETER_HINT ? Bias.Left : Bias.Right;
			const at = r.offsetAt(doc, version, positionFrom(h.getDynamicField("position")), bias);
			if (at === null) {
				done(null);
				return;
			}
			const label = labelOf(h.getDynamicField("label"));
			const left = h.getDynamicField("paddingLeft").asBoolean(false) && !label.startsWith(" ") ? " " : "";
			const right = h.getDynamicField("paddingRight").asBoolean(false) && !label.endsWith(" ") ? " " : "";
			found.push({ at: at as int32, text: left + label + right, bias });
		}
		done(found);
	}, (message: string): void => { done(null); });
}

when (testBuild) {
	import { reply, serving } from "../testing";

	test "inlay hints map onto the text now, padded, a parameter's kept left of an insert, and a stale answer is dropped" {
		const [server, wire, d] = serving("let x = add(1, 2);\n");
		let found: Inlay[] | null = null;
		const id = inlayHints(server.requests, d, 0, d.length(), (f: Inlay[] | null): void => { found = f; });
		const asked = wire.last();
		assert asked.includes("\"method\":\"textDocument/inlayHint\"") && asked.includes("\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":1,\"character\":0}}");
		const _e = d.splice({ from: 0, to: 0, text: "  " });
		server.receive(reply(id, "[{\"position\":{\"line\":0,\"character\":5},\"label\":\": int32\",\"kind\":1},"
			+ "{\"position\":{\"line\":0,\"character\":12},\"label\":[{\"value\":\"a\"},{\"value\":\":\"}],\"kind\":2,\"paddingRight\":true},"
			+ "{\"position\":{\"line\":0,\"character\":15},\"label\":\"b: \",\"kind\":2,\"paddingLeft\":true,\"paddingRight\":true}]"));
		const f = found as Inlay[];
		assert f.length == 3 && f[0].at == 7 && f[0].text == ": int32" && f[0].bias == Bias.Right;
		assert f[1].at == 14 && f[1].text == "a: " && f[1].bias == Bias.Left && f[2].text == " b: ";
		let late: Inlay[] | null = [];
		const lid = inlayHints(server.requests, d, 0, d.length(), (g: Inlay[] | null): void => { late = g; });
		for (let k = 0; k < 11; k++) {
			const _x = d.splice({ from: 0, to: 0, text: "x" });
			server.changed(d);
		}
		server.receive(reply(lid, "[{\"position\":{\"line\":0,\"character\":5},\"label\":\": int32\",\"kind\":1}]"));
		assert late === null;
	}
}
