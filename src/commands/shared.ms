import { Bias, Document, Edit } from "../model/core/document";
import { Editor, mapThrough } from "../model/core/editor";
import { wordAt } from "../model/core/motion";
import { Sel, cursorAt, span } from "../model/core/selection";

export type Target = (doc: Document, at: int32) => int32;

export function reselect(e: Editor, each: (s: Sel) => Sel): void {
	const next: Sel[] = [];
	for (const s of e.selections.ranges) { next.push(each(s)); }
	e.select({ ranges: next, primary: e.selections.primary });
}

export function replacePrimary(e: Editor, s: Sel): void {
	const next = e.selections.ranges.slice(0, e.selections.ranges.length);
	next[e.selections.primary] = s;
	e.select({ ranges: next, primary: e.selections.primary });
}

export function addPrimary(e: Editor, s: Sel): void {
	const next = e.selections.ranges.slice(0, e.selections.ranges.length);
	next.push(s);
	e.select({ ranges: next, primary: (next.length as int32) - 1 });
}

export function moved(e: Editor, extend: boolean, target: (doc: Document, s: Sel) => int32): void {
	reselect(e, (s: Sel): Sel => {
		const head = target(e.doc, s);
		return extend ? span(s.anchor, head) : cursorAt(head);
	});
}

export function linesOf(doc: Document, s: Sel): [int32, int32] {
	const first = doc.lineOf(s.start());
	let last = doc.lineOf(s.end());
	if (last > first && doc.lineStart(last) == s.end()) { last -= 1; }
	return [first, last];
}

export function afterLine(doc: Document, line: int32): int32 {
	return line + 1 < doc.lineCount() ? doc.lineStart(line + 1) : doc.length();
}

export function lineSpan(doc: Document, at: int32): Sel {
	const line = doc.lineOf(at);
	return span(doc.lineStart(line), afterLine(doc, line));
}

export function wordSpan(doc: Document, at: int32): Sel {
	const [from, to] = wordAt(doc, at);
	return span(from, to);
}

export function touchedLines(e: Editor): Vec<int32> {
	let lines: Vec<int32> = [];
	for (const s of e.selections.ranges) {
		const [first, last] = linesOf(e.doc, s);
		for (let line = first; line <= last; line++) {
			if (lines.length == 0 || lines[lines.length - 1] < line) { lines.push(line); }
		}
	}
	return lines;
}

export function rewriteLines(e: Editor, edits: Edit[]): void {
	if (edits.length == 0) { return; }
	e.begin();
	const applied = e.change(edits);
	reselect(e, (s: Sel): Sel => {
		const start = mapThrough(s.start(), applied, Bias.Left);
		const end = mapThrough(s.end(), applied, s.isEmpty() ? Bias.Left : Bias.Right);
		return s.anchor <= s.head ? span(start, end) : span(end, start);
	});
	e.end();
}

export function deleteEach(e: Editor, group: string, around: (doc: Document, at: int32) => Sel): void {
	const edits: Edit[] = [];
	let lastTo = 0;
	for (const s of e.selections.ranges) {
		const range = s.isEmpty() ? around(e.doc, s.head) : s;
		const from = Math.max(range.start(), lastTo);
		const to = Math.max(range.end(), from);
		edits.push({ from, to, text: "" });
		lastTo = to;
	}
	e.begin();
	e.groupAs(group);
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (const change of applied) { next.push(cursorAt(change.from)); }
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

export struct LineGroup {
	first: int32;
	last: int32;
	members: int32;
}

export function lineGroups(e: Editor, touching: boolean): LineGroup[] {
	const groups: LineGroup[] = [];
	for (const s of e.selections.ranges) {
		const [first, last] = linesOf(e.doc, s);
		const k = groups.length - 1;
		if (k >= 0 && first <= groups[k].last + (touching ? 1 : 0)) {
			groups[k] = {
				first: groups[k].first,
				last: Math.max(last, groups[k].last),
				members: groups[k].members + 1,
			};
		} else {
			groups.push({ first, last, members: 1 });
		}
	}
	return groups;
}

export function shiftEach(e: Editor, groups: LineGroup[], shifts: int32[]): Sel[] {
	const next: Sel[] = [];
	let i = 0;
	for (let g = 0; g < groups.length; g++) {
		for (let m = 0; m < groups[g].members; m++) {
			const s = e.selections.ranges[i];
			next.push({ anchor: s.anchor + shifts[g], head: s.head + shifts[g], goal: s.goal });
			i += 1;
		}
	}
	return next;
}

export function commit(e: Editor, edits: Edit[], next: Sel[]): void {
	if (edits.length == 0) { return; }
	e.begin();
	const _applied = e.change(edits);
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

export function replaceTargets(e: Editor, targets: Sel[], texts: string[], primary: int32): void {
	const edits: Edit[] = [];
	const edited: int32[] = [];
	let lastTo = 0;
	for (let i = 0; i < targets.length; i++) {
		const t = targets[i];
		const changes = t.start() >= lastTo && texts[i] != e.doc.slice(t.start(), t.end());
		edited.push(changes ? edits.length : -1);
		if (changes) {
			edits.push({ from: t.start(), to: t.end(), text: texts[i] });
			lastTo = t.end();
		}
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let i = 0; i < targets.length; i++) {
		const t = targets[i];
		let from = mapThrough(t.start(), applied, Bias.Left);
		let to = mapThrough(t.end(), applied, Bias.Left);
		if (edited[i] >= 0) {
			from = applied[edited[i]].from;
			to = from + applied[edited[i]].inserted;
		}
		next.push(t.anchor <= t.head ? span(from, to) : span(to, from));
	}
	e.select({ ranges: next, primary });
	e.end();
}
