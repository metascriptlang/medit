import { Document } from "../../model/core/document";
import { Diagnostic } from "../../model/assist/diagnostics";
import { CodeAction } from "../../model/assist/actions";
import { present, quoted, withField } from "../protocol/json";
import { Range, positionOf } from "../protocol/position";
import { EditsDone, Requests, Seen, documentParams } from "../requests";

const INVOKED: int32 = 1;

// A diagnostic as the server sent it, its range as the document is now.
function diagnosticText(doc: Document, d: Diagnostic): string {
	const r: Range = { start: doc.positionOf(d.from), end: doc.positionOf(d.to) };
	let text = `{"range":${JSON.stringify<Range>(r)}`;
	const parsed = JSON.parseValue(d.raw);
	const sent: JsonValue = parsed.ok ? parsed.value : jsonNull();
	const keys: string[] = match (sent.kind) {
		JsonKind.Object => sent.keys,
		_ => [],
	};
	for (const key of keys) {
		if (key != "range") { text += `,${quoted(key)}:${stringify(sent.getDynamicField(key))}`; }
	}
	if (keys.length == 0) { text += `,"severity":${d.severity as int32},"message":${quoted(d.message)}`; }
	return text + "}";
}

function isCommand(a: JsonValue): boolean { return a.getDynamicField("command").kind == JsonKind.String; }

// The actions offered for a range, with the diagnostics over it as the context.
export function codeActions(r: Requests, doc: Document, from: int32, to: int32, diagnostics: Diagnostic[], done: (found: CodeAction[] | null) => void): int32 {
	if (!r.provides("codeActionProvider")) { return -1; }
	const range: Range = { start: doc.positionOf(from), end: doc.positionOf(to) };
	const context = diagnostics.map((d: Diagnostic): string => diagnosticText(doc, d)).join(",");
	const params = withField(withField(documentParams(r, doc), "range", JSON.stringify<Range>(range)),
		"context", `{"diagnostics":[${context}],"triggerKind":${INVOKED}}`);
	return r.request(doc, "textDocument/codeAction", params, (result: JsonValue, version: int32): void => {
		const found: CodeAction[] = [];
		for (let i = 0; i < result.length(); i++) {
			const a = result.at(i);
			if (present(a.getDynamicField("disabled"))) { continue; }
			const command = isCommand(a);
			found.push({
				title: a.getDynamicField("title").asString().split("\n").join(""),
				kind: command ? "" : a.getDynamicField("kind").asString(),
				preferred: !command && a.getDynamicField("isPreferred").asBoolean(false),
				raw: stringify(a),
			});
		}
		done(found);
	}, (message: string): void => { done(null); });
}

// Applies an action: resolves its edit when the server leaves that for later, then gives its
// edit, or else runs its command, whose edits come back through workspace/applyEdit.
export function applyAction(r: Requests, doc: Document, action: CodeAction, done: EditsDone): int32 {
	if (!r.ready() || !r.isOpen(doc)) { return -1; }
	const parsed = JSON.parseValue(action.raw);
	if (!parsed.ok) { return -1; }
	const a = parsed.value;
	const resolvable = r.option("codeActionProvider", "resolveProvider");
	const seen = r.versions(doc);
	if (!isCommand(a) && resolvable && present(a.getDynamicField("data")) && !present(a.getDynamicField("edit"))) {
		return r.request(doc, "codeAction/resolve", action.raw, (result: JsonValue, version: int32): void => {
			applied(r, doc, seen, result, done);
		}, (message: string): void => { done(null, 0, message); });
	}
	return applied(r, doc, seen, a, done);
}

function applied(r: Requests, doc: Document, seen: Seen, a: JsonValue, done: EditsDone): int32 {
	const edit = a.getDynamicField("edit");
	if (present(edit.getDynamicField("changes")) || present(edit.getDynamicField("documentChanges"))) {
		r.workspaceEdit(doc, seen, edit, done);
		return 0;
	}
	const command = isCommand(a) ? a : a.getDynamicField("command");
	if (!present(command)) {
		done([], 0, null);
		return 0;
	}
	const name = command.getDynamicField("command").asString();
	if (!r.triggers("executeCommandProvider", "commands").includes(name)) {
		done(null, 0, `the server does not list the command ${name}`);
		return 0;
	}
	const args = command.getDynamicField("arguments");
	const params = `{"command":${quoted(name)},"arguments":${present(args) ? stringify(args) : "[]"}}`;
	return r.request(doc, "workspace/executeCommand", params, (result: JsonValue, version: int32): void => {
		done([], 0, null);
	}, (message: string): void => { done(null, 0, message); });
}

when (testBuild) {
	import { Edit } from "../../model/core/document";
	import { Severity } from "../../model/assist/diagnostics";
	import { framed } from "../protocol/rpc";
	import { Away } from "../workspaceEdit";
	import { reply, serving } from "../testing";

	test "code actions carry the diagnostics over the range, and apply by their edit, by resolving it, or by a command" {
		const [server, wire, d] = serving("let  x = 1;\n");
		const warned: Diagnostic = {
			from: 4, to: 5, severity: Severity.Warning, message: "spaces", source: "fmt", unnecessary: false,
			raw: "{\"range\":{\"start\":{\"line\":0,\"character\":3},\"end\":{\"line\":0,\"character\":4}},\"code\":7,\"message\":\"spaces\"}",
		};
		let found: CodeAction[] | null = null;
		const id = codeActions(server.requests, d, 0, 4, [warned], (a: CodeAction[] | null): void => { found = a; });
		const asked = wire.last();
		assert asked.includes("\"method\":\"textDocument/codeAction\"") && asked.includes("\"triggerKind\":1");
		assert asked.includes("\"diagnostics\":[{\"range\":{\"start\":{\"line\":0,\"character\":4},\"end\":{\"line\":0,\"character\":5}},\"code\":7,\"message\":\"spaces\"}]");
		const here = "\"file:///a.ms\":[{\"range\":{\"start\":{\"line\":0,\"character\":3},\"end\":{\"line\":0,\"character\":5}},\"newText\":\" \"}]";
		server.receive(reply(id, `[{"title":"Fix:\\nline","kind":"quickfix","isPreferred":true,"edit":{"changes":{${here}}}},`
			+ "{\"title\":\"Later\",\"kind\":\"refactor\",\"data\":1},{\"title\":\"All\",\"command\":\"fix.all\",\"arguments\":[1]},"
			+ "{\"title\":\"Other\",\"command\":{\"title\":\"Other\",\"command\":\"other\"}},{\"title\":\"Off\",\"disabled\":{\"reason\":\"no\"}}]"));
		const f = found as CodeAction[];
		assert f.length == 4 && f[0].title == "Fix:line" && f[0].kind == "quickfix" && f[0].preferred && f[2].kind == "" && !f[2].preferred;
		let edits: Edit[] | null = null;
		let others: int32 = -1;
		const errors: Array<string | null> = [];
		const keep = (e: Edit[] | null, o: int32, x: string | null): void => {
			edits = e;
			others = o;
			errors.push(x);
		};
		server.editsElsewhere((files: Away[]): string | null => null);
		const rid = applyAction(server.requests, d, f[1], keep);
		const resolving = wire.last();
		assert resolving.includes("\"method\":\"codeAction/resolve\"") && resolving.includes("\"data\":1");
		server.receive(reply(rid, `{"title":"Later","edit":{"changes":{${here},"file:///b.ms":[{"range":{"start":{"line":0,"character":0},"end":{"line":0,"character":0}},"newText":"x"}]}}}`));
		assert edits !== null && (edits as Edit[]).length == 1 && others == 1 && errors[0] === null;
		const _u = applyAction(server.requests, d, f[3], keep);
		assert edits === null && errors[1] == "the server does not list the command other";
		let asked2: Edit[] = [];
		server.applyEdits(d, (e: Edit[], o: int32): string | null => {
			asked2 = e;
			return null;
		});
		const cid = applyAction(server.requests, d, f[2], keep);
		assert wire.last().includes("\"command\":\"fix.all\",\"arguments\":[1]");
		server.receive(framed("{\"jsonrpc\":\"2.0\",\"id\":40,\"method\":\"workspace/applyEdit\",\"params\":{\"edit\":{\"changes\":{"
			+ "\"file:///a.ms\":[{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":3}},\"newText\":\"var\"}]}}}}"));
		assert asked2.length == 1 && asked2[0].text == "var" && wire.last().includes("\"id\":40,\"result\":{\"applied\":true}");
		server.receive(reply(cid, "null"));
		assert edits !== null && (edits as Edit[]).length == 0 && errors[2] === null;
		const _a = applyAction(server.requests, d, f[0], keep);
		const _s = d.splice((edits as Edit[])[0]);
		assert d.text() == "let x = 1;\n";
	}
}
