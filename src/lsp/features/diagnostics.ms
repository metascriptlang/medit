import { Bias, Document } from "../../model/core/document";
import { Diagnostic, Problem, Severity } from "../../model/assist/diagnostics";
import { tagged } from "../protocol/json";
import { rangeOf } from "../protocol/position";
import { sameFile } from "../protocol/uri";
import { Requests } from "../requests";

const UNNECESSARY: int32 = 1;

function severityOf(n: int32): Severity {
	return n == 1 ? Severity.Error : n == 2 ? Severity.Warning : n == 3 ? Severity.Information : Severity.Hint;
}

export function problemsOf(params: JsonValue): Problem[] {
	const list = params.getDynamicField("diagnostics");
	const out: Problem[] = [];
	for (let i = 0; i < list.length(); i++) {
		const d = list.at(i);
		const range = rangeOf(d.getDynamicField("range"));
		out.push({
			line: range.start.line,
			character: range.start.character,
			endLine: range.end.line,
			endCharacter: range.end.character,
			severity: severityOf(d.getDynamicField("severity").asInt32(1)),
			message: d.getDynamicField("message").asString(),
			source: d.getDynamicField("source").asString(),
			unnecessary: tagged(d.getDynamicField("tags"), UNNECESSARY),
			raw: stringify(d),
		});
	}
	return out;
}

export function placed(r: Requests, doc: Document, version: int32 | null, problems: Problem[]): Diagnostic[] | null {
	if (!r.isOpen(doc)) { return null; }
	const out: Diagnostic[] = [];
	for (const p of problems) {
		const from = r.offsetAt(doc, version, { line: p.line, character: p.character }, Bias.Right);
		const to = r.offsetAt(doc, version, { line: p.endLine, character: p.endCharacter }, Bias.Left);
		if (from === null || to === null) { return null; }
		out.push({
			from: from as int32,
			to: Math.max(from as int32, to as int32),
			severity: p.severity,
			message: p.message,
			source: p.source,
			unnecessary: p.unnecessary,
			raw: p.raw,
		});
	}
	return out;
}

// Null when the diagnostics name another document, or a version whose text is no longer kept.
export function diagnosticsOf(r: Requests, doc: Document, params: JsonValue): Diagnostic[] | null {
	if (!r.isOpen(doc) || !sameFile(params.getDynamicField("uri").asString(), r.uriOf(doc))) { return null; }
	const v = params.getDynamicField("version");
	const version: int32 | null = v.kind == JsonKind.Null ? null : v.asInt32();
	if (version !== null && !r.keeps(doc, version as int32)) { return null; }
	return placed(r, doc, version, problemsOf(params));
}

when (testBuild) {
	import { serving } from "../testing";

	test "diagnostics map from the text the server saw onto the text now" {
		const [server, wire, d] = serving("ab\ncd\n");
		const _e = d.splice({ from: 0, to: 0, text: "xx\n" });
		const stale = JSON.parseValue("{\"uri\":\"file:///a.ms\",\"version\":7,\"diagnostics\":[]}");
		assert stale.ok;
		if (stale.ok) { assert diagnosticsOf(server.requests, d, stale.value) === null; }
		const params = JSON.parseValue("{\"uri\":\"file:///a.ms\",\"diagnostics\":[{\"range\":{\"start\":{\"line\":1,\"character\":0},\"end\":{\"line\":1,\"character\":2}},\"severity\":2,\"message\":\"m\",\"source\":\"s\",\"tags\":[1]}]}");
		assert params.ok;
		if (params.ok) {
			const found = diagnosticsOf(server.requests, d, params.value);
			assert found !== null;
			if (found !== null) {
				assert found.length == 1;
				assert found[0].from == 6 && found[0].to == 8 && found[0].severity == Severity.Warning;
				assert found[0].unnecessary;
			}
			const other = JSON.parseValue("{\"uri\":\"file:///other\"}");
			if (other.ok) { assert diagnosticsOf(server.requests, d, other.value) === null; }
		}
	}

	test "a problem's severity reads 1 to 4 as error to hint, and an error when it is missing" {
		const parsed = JSON.parseValue("{\"diagnostics\":[{\"severity\":3},{\"severity\":4},{}]}");
		assert parsed.ok;
		if (parsed.ok) {
			const p = problemsOf(parsed.value);
			assert p.length == 3 && p[0].severity == Severity.Information && p[1].severity == Severity.Hint;
			assert p[2].severity == Severity.Error && !p[2].unnecessary && p[2].message == "";
		}
	}

	test "problems are placed only on an open document" {
		const [server, wire, d] = serving("ab\n");
		const problem: Problem = {
			line: 0, character: 1, endLine: 0, endCharacter: 0, severity: Severity.Error,
			message: "m", source: "", unnecessary: false, raw: "{}",
		};
		const found = placed(server.requests, d, null, [problem]);
		assert found !== null && (found as Diagnostic[])[0].from == 1 && (found as Diagnostic[])[0].to == 1;
		assert placed(server.requests, new Document("x"), null, []) === null;
	}
}
