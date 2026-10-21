import { Document, Edit } from "../model/core/document";
import { refined } from "../model/editing/patch";
import { Range, offsetOf, rangeOf } from "./protocol/position";
import { present } from "./protocol/json";
import { EditsDone, Opened, Requests, Seen, textEdits } from "./requests";

export struct AwayEdit {
	range: Range;
	text: string;
}

export struct Away {
	uri: string;
	edits: AwayEdit[];
}

export function editsIn(doc: Document, away: Away): Edit[] {
	return refined(doc, away.edits.map((e: AwayEdit): Edit => ({
		from: offsetOf(doc, e.range.start),
		to: offsetOf(doc, e.range.end),
		text: e.text.split("\r\n").join("\n"),
	})));
}

export function notOpen(files: Away[]): string | null {
	const n = files.length;
	return `the edit changes ${n} file${n == 1 ? " that is" : "s that are"} not open`;
}

function awayEdits(list: JsonValue): AwayEdit[] {
	const edits: AwayEdit[] = [];
	for (let k = 0; k < list.length(); k++) {
		const e = list.at(k);
		edits.push({ range: rangeOf(e.getDynamicField("range")), text: e.getDynamicField("newText").asString() });
	}
	return edits;
}

// Splits a workspace edit by document: `done` gets the edits to `asked`, after every other open
// document took its own through `Opened.apply` and `elsewhere` took the files that are not open;
// the first of them to refuse refuses the whole edit.
export function workspaceEdit(
	r: Requests,
	elsewhere: (files: Away[]) => string | null,
	asked: Document | null,
	seen: Seen,
	edit: JsonValue,
	done: EditsDone,
): void {
	if (present(edit.getDynamicField("documentChanges"))) {
		done(null, 0, "the answer edits through documentChanges, which medic does not ask for");
		return;
	}
	const changes = edit.getDynamicField("changes");
	let mine: Edit[] = [];
	const handed: Array<[Opened, Edit[]]> = [];
	const away: Away[] = [];
	const keys: string[] = match (changes.kind) {
		JsonKind.Object => changes.keys,
		_ => [],
	};
	for (const key of keys) {
		const list = changes.getDynamicField(key);
		const i = r.held(seen, key);
		if (i < 0) {
			const edits = awayEdits(list);
			if (edits.length > 0) { away.push({ uri: key, edits }); }
			continue;
		}
		const o = seen[i][0];
		const edits = textEdits(r, o.doc, seen[i][1], list);
		if (edits === null) {
			done(null, 0, "the answer names text no longer kept");
			return;
		}
		if (o.doc === asked) { mine = edits as Edit[]; }
		else if ((edits as Edit[]).length > 0) { handed.push([o, edits as Edit[]]); }
	}
	if (away.length > 0) {
		const refused = elsewhere(away);
		if (refused !== null) {
			done(null, 0, refused as string);
			return;
		}
	}
	const others = (handed.length + away.length) as int32;
	for (const [o, edits] of handed) {
		const refused = o.apply(edits, others);
		if (refused !== null) {
			done(null, 0, refused as string);
			return;
		}
	}
	done(mine, others, null);
}

when (testBuild) {
	test "a file's edits land at their offsets now, line breaks made LF, and the files not open are counted" {
		const away: Away = {
			uri: "file:///b.ms",
			edits: [{ range: { start: { line: 1, character: 1 }, end: { line: 1, character: 2 } }, text: "x\r\ny" }],
		};
		const edits = editsIn(new Document("ab\ncd\n"), away);
		assert edits.length == 1 && edits[0].from == 4 && edits[0].to == 5 && edits[0].text == "x\ny";
		assert notOpen([away]) == "the edit changes 1 file that is not open";
		assert notOpen([away, away]) == "the edit changes 2 files that are not open";
	}
}
