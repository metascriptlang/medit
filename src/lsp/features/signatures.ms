import { Document } from "../../model/core/document";
import { Parameter, Signature, SignatureAsk, SignatureHelp } from "../../model/assist/signatures";
import { present, quoted, withField } from "../protocol/json";
import { documentationOf } from "../protocol/markup";
import { byteColumn } from "../protocol/position";
import { Requests, positionParams } from "../requests";

// A parameter's label is either its text, found in the signature's label, or a UTF-16 range of it.
function parameterOf(label: string, p: JsonValue): Parameter {
	const l = p.getDynamicField("label");
	const doc = p.getDynamicField("documentation");
	const documentation = present(doc) ? documentationOf(doc) : "";
	if (l.kind == JsonKind.Array && l.length() == 2) {
		const a = l.at(0).asInt32(-1);
		const b = l.at(1).asInt32(-1);
		if (a < 0 || a >= b) { return { from: -1, to: -1, documentation }; }
		return { from: byteColumn(label, a), to: byteColumn(label, b), documentation };
	}
	const text = l.asString();
	const at = text.byteLength == 0 ? -1 : label.indexOf(text);
	if (at < 0) { return { from: -1, to: -1, documentation }; }
	const from = byteColumn(label, at as int32);
	return { from, to: from + (text.byteLength as int32), documentation };
}

function signatureOf(v: JsonValue, shared: JsonValue): Signature {
	const label = v.getDynamicField("label").asString();
	const list = v.getDynamicField("parameters");
	const parameters: Parameter[] = [];
	for (let i = 0; i < list.length(); i++) { parameters.push(parameterOf(label, list.at(i))); }
	const own = v.getDynamicField("activeParameter");
	const doc = v.getDynamicField("documentation");
	return {
		label,
		documentation: present(doc) ? documentationOf(doc) : "",
		parameters,
		active: present(own) ? own.asInt32(0) : shared.asInt32(0),
	};
}

// The signatures of the call around the offset, with the one shown before sent back on a
// retrigger so the server can keep it; `done` gets null when there are none.
export function signatureHelp(r: Requests, doc: Document, q: SignatureAsk, done: (help: SignatureHelp | null) => void): int32 {
	if (!r.provides("signatureHelpProvider")) { return -1; }
	let context = `{"triggerKind":${q.trigger as int32},"isRetrigger":${q.shown !== null ? "true" : "false"}`;
	if (q.character !== null) { context += `,"triggerCharacter":${quoted(q.character as string)}`; }
	if (q.shown !== null) {
		const shown = q.shown as SignatureHelp;
		context += `,"activeSignatureHelp":{"signatures":${shown.raw},"activeSignature":${shown.active}}`;
	}
	const params = withField(positionParams(r, doc, q.offset), "context", context + "}");
	return r.request(doc, "textDocument/signatureHelp", params, (result: JsonValue, version: int32): void => {
		const list = result.getDynamicField("signatures");
		if (!present(result) || list.length() == 0) {
			done(null);
			return;
		}
		const shared = result.getDynamicField("activeParameter");
		const signatures: Signature[] = [];
		for (let i = 0; i < list.length(); i++) { signatures.push(signatureOf(list.at(i), shared)); }
		done({ signatures, active: result.getDynamicField("activeSignature").asInt32(0), raw: stringify(list) });
	}, (message: string): void => { done(null); });
}

when (testBuild) {
	import { SignatureTrigger } from "../../model/assist/signatures";
	import { reply, serving } from "../testing";

	test "signature help finds parameters by text or UTF-16 range and sends the shown help back on a retrigger" {
		const [server, wire, d] = serving("f(1, ");
		let got: SignatureHelp | null = null;
		const ask: SignatureAsk = { offset: 5, trigger: SignatureTrigger.Character, character: ",", shown: null };
		const id = signatureHelp(server.requests, d, ask, (h: SignatureHelp | null): void => { got = h; });
		assert wire.last().includes("\"context\":{\"triggerKind\":2,\"isRetrigger\":false,\"triggerCharacter\":\",\"}}");
		server.receive(reply(id, "{\"activeSignature\":1,\"activeParameter\":1,\"signatures\":["
			+ "{\"label\":\"f(é: int32, b: string)\",\"parameters\":[{\"label\":[2,10]},{\"label\":\"b: string\",\"documentation\":\"the b\"}]},"
			+ "{\"label\":\"f(x)\",\"activeParameter\":0,\"documentation\":{\"kind\":\"markdown\",\"value\":\"**f**\"},\"parameters\":[{\"label\":\"y\"}]}]}"));
		assert got !== null;
		const h = got as SignatureHelp;
		assert h.active == 1 && h.signatures.length == 2;
		const first = h.signatures[0];
		assert first.active == 1 && first.parameters[0].from == 2 && first.parameters[0].to == 11;
		assert first.parameters[1].from == 13 && first.parameters[1].to == 22 && first.parameters[1].documentation == "the b";
		const second = h.signatures[1];
		assert second.active == 0 && second.documentation == "**f**" && second.parameters[0].from == -1;
		const _again = signatureHelp(server.requests, d, { ...ask, trigger: SignatureTrigger.ContentChange, character: null, shown: { ...h, active: 0 } }, (x: SignatureHelp | null): void => {});
		const sent = wire.last();
		assert sent.includes("\"isRetrigger\":true,\"activeSignatureHelp\":{\"signatures\":[{\"label\":\"f(") && sent.includes("\"activeSignature\":0}}");
		let none = true;
		const nid = signatureHelp(server.requests, d, ask, (x: SignatureHelp | null): void => { none = x === null; });
		server.receive(reply(nid, "null"));
		assert none;
	}
}
