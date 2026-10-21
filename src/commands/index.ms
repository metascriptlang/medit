import { Bias, Document, Edit } from "../model/core/document";
import { Editor, mapThrough } from "../model/core/editor";
import {
	columnOf,
	indentEnd,
	isWordByte,
	nextCluster,
	offsetAtColumn,
	prevCluster,
	smartHome,
	subwordLeft,
	subwordRight,
	wordAt,
	wordLeft,
	wordRight,
} from "../model/core/motion";
import { Sel, Selections, cursorAt, primaryRange, sameSelections, single, span } from "../model/core/selection";
import { Query, nextMatch, prevMatch, selectAllMatches } from "../model/navigation/find";
import { pairAround, typeText } from "../model/editing/pairs";
import { BracketPair, enclosingBrackets } from "../model/editing/brackets";
import { MenuMove } from "../model/assist/completer";
import { Seek } from "../model/assist/references";
import { Expander } from "../model/navigation/expand";
import { Folds, lineAfter, shownEnd, shownLine } from "../model/navigation/folds";
import { BlockComment, DocComment } from "../model/core/language";
import { Workspace, noWorkspace } from "../model/workspace/workspace";
import { acceptLater } from "../model/assist/completion";
import { savedEdits } from "../model/assist/format";
import {
	WordCase,
	oppositeCase,
	reversedLines,
	sortedLines,
	toWordCase,
	toggledCase,
	uniqueLines,
} from "../model/editing/transform";
import { VisualRow, cellIn, offsetIn, rowIndexOf, rowsOf } from "../view/wrap";

const OUTDENT_SPACES: int32 = 4;
const DOC_ALIGN = " ";
const OPENERS = "([{";
const CLOSERS = ")]}";

export interface Clip {
	write: (text: string) => void;
	read: (done: (text: string) => void) => void;
}

export interface Context {
	pageRows: () => int32;
	wrapWidth: () => int32;
	toggleWrap: () => void;
	clip: Clip;
	save: (text: string) => string | null;
	findBar: (replace: boolean) => void;
	goToLine: () => void;
	findAgain: (backwards: boolean) => void;
	hover: () => void;
	goTo: (seek: Seek) => void;
	goToDiagnostic: (forward: boolean) => void;
	showCompletions: () => void;
	completionMenu: (move: MenuMove) => void;
	confirmCompletion: (replace: boolean | null) => void;
	hideCompletions: () => void;
	showSignatureHelp: () => void;
	cycleSignature: (forward: boolean) => void;
	hideSignatureHelp: () => void;
	format: (selections: boolean) => void;
	rename: () => void;
	findReferences: () => void;
	moveList: (move: MenuMove) => void;
	confirmList: () => void;
	hideList: () => void;
	codeActions: () => void;
	toggleInlayHints: () => void;
	outline: () => void;
	palette: () => void;
	workspace: Workspace;
	navigate: (back: boolean) => void;
	expander: Expander;
	folds: Folds;
	scrollRows: (rows: int32) => void;
}

export type Command = (e: Editor, cx: Context) => void;

type Motion = (e: Editor, cx: Context, extend: boolean) => void;
type Target = (doc: Document, at: int32) => int32;

function reselect(e: Editor, each: (s: Sel) => Sel): void {
	const next: Sel[] = [];
	for (const s of e.selections.ranges) { next.push(each(s)); }
	e.select({ ranges: next, primary: e.selections.primary });
}

function replacePrimary(e: Editor, s: Sel): void {
	const next = e.selections.ranges.slice(0, e.selections.ranges.length);
	next[e.selections.primary] = s;
	e.select({ ranges: next, primary: e.selections.primary });
}

function addPrimary(e: Editor, s: Sel): void {
	const next = e.selections.ranges.slice(0, e.selections.ranges.length);
	next.push(s);
	e.select({ ranges: next, primary: (next.length as int32) - 1 });
}

function moved(e: Editor, extend: boolean, target: (doc: Document, s: Sel) => int32): void {
	reselect(e, (s: Sel): Sel => {
		const head = target(e.doc, s);
		return extend ? span(s.anchor, head) : cursorAt(head);
	});
}

function outsideFolds(cx: Context, target: (doc: Document, s: Sel) => int32): (doc: Document, s: Sel) => int32 {
	return (doc: Document, s: Sel): int32 => {
		const head = target(doc, s);
		return cx.folds.clipped(doc, head, head > s.head);
	};
}

function jump(to: Target): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => {
		moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => to(doc, s.head)));
	};
}

function step(by: Target, toStart: boolean): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => {
		moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => {
			if (!extend && !s.isEmpty()) { return toStart ? s.start() : s.end(); }
			return by(doc, s.head);
		}));
	};
}

function byRows(rows: int32): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => { vertical(e, cx, extend, rows); };
}

function byPages(pages: int32): Motion {
	return (e: Editor, cx: Context, extend: boolean): void => {
		vertical(e, cx, extend, pages * cx.pageRows());
	};
}

function docStart(doc: Document, at: int32): int32 { return 0; }
function docEnd(doc: Document, at: int32): int32 { return doc.length(); }

function rowAt(doc: Document, cx: Context, at: int32): VisualRow {
	const rows = rowsOf(doc, doc.lineOf(at), cx.wrapWidth(), [], cx.folds.shown(doc));
	return rows[rowIndexOf(rows, at)];
}

function toRowStart(e: Editor, cx: Context, extend: boolean): void {
	moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => {
		const r = rowAt(doc, cx, s.head);
		const soft = r.from;
		const home = doc.lineOf(s.head) == r.line ? s.head : doc.lineEnd(r.line);
		return soft > indentEnd(doc, r.line) && s.head != soft ? soft : doc.smartHome(home);
	}));
}

function toRowEnd(e: Editor, cx: Context, extend: boolean): void {
	moved(e, extend, outsideFolds(cx, (doc: Document, s: Sel): int32 => {
		const r = rowAt(doc, cx, s.head);
		const soft = r.last ? r.to : prevCluster(doc, r.to);
		return s.head != soft ? soft : doc.shownEnd(cx.folds.shown(doc), r.line);
	}));
}

function vertical(e: Editor, cx: Context, extend: boolean, rows: int32): void {
	const doc = e.doc;
	const width = cx.wrapWidth();
	const last = doc.lineCount() - 1;
	const folds = cx.folds.shown(doc);
	reselect(e, (s: Sel): Sel => {
		let line = doc.shownLine(folds, doc.lineOf(s.head));
		let lineRows = rowsOf(doc, line, width, [], folds);
		let row = rowIndexOf(lineRows, s.head);
		const goal = s.goal !== null ? s.goal as int32 : cellIn(doc, lineRows[row], s.head, [], folds);
		row += rows;
		while (row < 0 && line > 0) {
			line = doc.shownLine(folds, line - 1);
			lineRows = rowsOf(doc, line, width, [], folds);
			row += lineRows.length as int32;
		}
		while (row >= (lineRows.length as int32)) {
			const below = doc.lineAfter(folds, line);
			if (below > last) { break; }
			row -= lineRows.length as int32;
			line = below;
			lineRows = rowsOf(doc, line, width, [], folds);
		}
		let head = 0;
		if (row >= (lineRows.length as int32)) { head = doc.length(); }
		else if (row >= 0) { head = offsetIn(doc, lineRows[row], goal, [], folds); }
		return { anchor: extend ? s.anchor : head, head, goal };
	});
}

function linesOf(doc: Document, s: Sel): [int32, int32] {
	const first = doc.lineOf(s.start());
	let last = doc.lineOf(s.end());
	if (last > first && doc.lineStart(last) == s.end()) { last -= 1; }
	return [first, last];
}

function afterLine(doc: Document, line: int32): int32 {
	return line + 1 < doc.lineCount() ? doc.lineStart(line + 1) : doc.length();
}

function lineSpan(doc: Document, at: int32): Sel {
	const line = doc.lineOf(at);
	return span(doc.lineStart(line), afterLine(doc, line));
}

function wordSpan(doc: Document, at: int32): Sel {
	const [from, to] = wordAt(doc, at);
	return span(from, to);
}

function touchedLines(e: Editor): Vec<int32> {
	let lines: Vec<int32> = [];
	for (const s of e.selections.ranges) {
		const [first, last] = linesOf(e.doc, s);
		for (let line = first; line <= last; line++) {
			if (lines.length == 0 || lines[lines.length - 1] < line) { lines.push(line); }
		}
	}
	return lines;
}

function rewriteLines(e: Editor, edits: Edit[]): void {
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

function deleteEach(e: Editor, group: string, around: (doc: Document, at: int32) => Sel): void {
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

function foldingTo(level: int32): Command {
	return (e: Editor, cx: Context): void => { const _folded = cx.folds.foldAtLevel(e, level); };
}

function deleteToward(group: string, by: Target): Command {
	return (e: Editor, cx: Context): void => {
		deleteEach(e, group, (doc: Document, at: int32): Sel => {
			const to = by(doc, at);
			return span(at, cx.folds.clipped(doc, to, to > at));
		});
	};
}

export function insertText(e: Editor, text: string): void {
	if (!text.includes("\n")) {
		typeText(e, text);
		return;
	}
	e.begin();
	e.replaceSelections(text);
	e.end();
}

function isBlank(b: int32): boolean { return b == " ".code || b == "\t".code; }

function blankLeft(doc: Document, limit: int32, at: int32): int32 {
	let k = at;
	while (k > limit && isBlank(doc.byteAt(k - 1))) { k -= 1; }
	return k;
}

function blankRight(doc: Document, at: int32): int32 {
	let k = at;
	while (k < doc.length() && isBlank(doc.byteAt(k))) { k += 1; }
	return k;
}

function commentContinued(e: Editor, line: int32, at: int32): string {
	if (e.lineComment === null) { return ""; }
	const marker = e.lineComment as string;
	const bare = marker.trimEnd();
	const doc = e.doc;
	const from = indentEnd(doc, line);
	if (at < from + bare.byteLength || doc.slice(from, from + bare.byteLength) != bare) { return ""; }
	if (e.blockComment !== null) {
		const open = (e.blockComment as BlockComment).open.trimEnd();
		const opens = doc.slice(from, Math.min(doc.lineEnd(line), from + open.byteLength)) == open;
		if (open.startsWith(bare) && opens) { return ""; }
	}
	return marker;
}

struct DocBreak {
	lead: string;
	extra: string | null;
}

function afterIndent(doc: Document, line: int32): [int32, string] {
	const from = blankRight(doc, doc.lineStart(line));
	return [from, doc.slice(from, doc.lineEnd(line))];
}

function commentOpenedAbove(e: Editor, c: DocComment, line: int32): int32 {
	if (e.blockComment === null) { return -1; }
	const open = (e.blockComment as BlockComment).open.trimEnd();
	const star = c.prefix.trimEnd();
	for (let l = line - 1; l >= 0; l--) {
		const [_from, text] = afterIndent(e.doc, l);
		if (text.startsWith(star)) {
			if (text.includes(c.close)) { return -1; }
			continue;
		}
		if (text.byteLength == 0) { continue; }
		const opened = text.byteLength < open.byteLength ? -1 : text.byteLastIndexOf(open, text.byteLength - open.byteLength);
		return opened >= 0 && text.byteIndexOf(c.close, opened + open.byteLength) < 0 ? l : -1;
	}
	return -1;
}

function docContinued(e: Editor, line: int32, at: int32): DocBreak | null {
	if (e.docComment === null) { return null; }
	const c = e.docComment as DocComment;
	const [from, text] = afterIndent(e.doc, line);
	const star = c.prefix.trimEnd();
	const afterOpen = text.startsWith(c.open) && at >= from + c.open.byteLength;
	const afterStar = text.startsWith(star) && at >= from + star.byteLength;
	if (!afterOpen && !(afterStar && commentOpenedAbove(e, c, line) >= 0)) { return null; }
	const close = text.byteIndexOf(c.close, 0);
	const closeAt = close < 0 ? -1 : from + close;
	if (closeAt >= 0 && at > closeAt) { return null; }
	return {
		lead: (afterOpen ? DOC_ALIGN : "") + c.prefix,
		extra: afterOpen && closeAt >= 0 ? (at == closeAt ? DOC_ALIGN : "") : null,
	};
}

function closingIndent(e: Editor, line: int32, at: int32): string | null {
	if (e.docComment === null) { return null; }
	const c = e.docComment as DocComment;
	const [from, text] = afterIndent(e.doc, line);
	if (!text.startsWith(c.close) || text.trimEnd() != c.close || at < from + c.close.byteLength) { return null; }
	const opener = commentOpenedAbove(e, c, line);
	if (opener < 0) { return null; }
	const start = e.doc.lineStart(opener);
	return e.doc.slice(start, blankRight(e.doc, start));
}

function newline(e: Editor, cx: Context): void {
	const doc = e.doc;
	const ranges = e.selections.ranges;
	const edits: Edit[] = [];
	const carets: int32[] = [];
	let lastTo = 0;
	for (let i = 0; i < ranges.length; i++) {
		const s = ranges[i];
		const line = doc.lineOf(s.start());
		const lineFrom = doc.lineStart(line);
		const closing = closingIndent(e, line, s.start());
		const indent = closing !== null ? closing as string : doc.slice(lineFrom, Math.min(indentEnd(doc, line), s.start()));
		let from = s.start();
		let to = s.end();
		let text = "\n" + indent;
		let caret = text.byteLength;
		const comment = s.isEmpty() ? commentContinued(e, line, from) : "";
		const docBreak = s.isEmpty() && comment == "" ? docContinued(e, line, from) : null;
		const before = Math.max(blankLeft(doc, lineFrom, from), lastTo);
		const opener = before > lineFrom ? OPENERS.indexOf(String.fromCharCode(doc.byteAt(before - 1))) : -1;
		if (comment != "") {
			text += comment;
			caret = text.byteLength;
		} else if (docBreak !== null) {
			const d = docBreak as DocBreak;
			text += d.lead;
			caret = text.byteLength;
			if (d.extra !== null) { text += "\n" + indent + (d.extra as string); }
		} else if (opener >= 0) {
			const inner = "\n" + indent + e.indent;
			const after = blankRight(doc, to);
			const nextFrom = i + 1 < ranges.length ? ranges[i + 1].start() : doc.length();
			from = before;
			text = inner;
			if (after < doc.length() && after <= nextFrom && doc.byteAt(after) == CLOSERS.byteAt(opener)) {
				to = after;
				text = inner + "\n" + indent;
			}
			caret = inner.byteLength;
		} else if (s.isEmpty() && from > lineFrom && from == indentEnd(doc, line) && lineFrom >= lastTo) {
			from = lineFrom;
		}
		edits.push({ from, to, text });
		carets.push(caret);
		lastTo = to;
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let i = 0; i < applied.length; i++) { next.push(cursorAt(applied[i].from + carets[i])); }
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function indent(e: Editor): void {
	const edits: Edit[] = [];
	for (const line of touchedLines(e)) {
		const at = e.doc.lineStart(line);
		edits.push({ from: at, to: at, text: e.indent });
	}
	rewriteLines(e, edits);
}

function outdentTo(doc: Document, line: int32, width: int32): int32 {
	const from = doc.lineStart(line);
	const end = doc.lineEnd(line);
	if (from < end && doc.byteAt(from) == "\t".code) { return from + 1; }
	const limit = Math.min(end, from + width);
	let to = from;
	while (to < limit && doc.byteAt(to) == " ".code) { to += 1; }
	return to;
}

function indentStopBefore(e: Editor, at: int32): int32 {
	const doc = e.doc;
	const from = doc.lineStart(doc.lineOf(at));
	if (at == from || at > blankRight(doc, from) || doc.byteAt(from) == "\t".code) { return at; }
	const unit = e.indent == "\t" ? OUTDENT_SPACES : e.indent.byteLength;
	return from + (((at - from - 1) / unit) as int32) * unit;
}

function outdent(e: Editor, cx: Context): void {
	const edits: Edit[] = [];
	for (const line of touchedLines(e)) {
		const from = e.doc.lineStart(line);
		const to = outdentTo(e.doc, line, e.indent == "\t" ? OUTDENT_SPACES : e.indent.byteLength);
		if (to > from) { edits.push({ from, to, text: "" }); }
	}
	rewriteLines(e, edits);
}

function tab(e: Editor, cx: Context): void {
	for (const s of e.selections.ranges) {
		if (e.doc.lineOf(s.start()) != e.doc.lineOf(s.end())) {
			indent(e);
			return;
		}
	}
	if (e.indent == "\t") {
		insertText(e, "\t");
		return;
	}
	const size = e.indent.byteLength;
	const edits: Edit[] = [];
	const carets: int32[] = [];
	for (const s of e.selections.ranges) {
		const text = " ".repeat(size - (s.start() - e.doc.lineStart(e.doc.lineOf(s.start()))) % size);
		edits.push({ from: s.start(), to: s.end(), text });
		carets.push(text.byteLength);
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let i = 0; i < applied.length; i++) { next.push(cursorAt(applied[i].from + carets[i])); }
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function allEmpty(e: Editor): boolean {
	for (const s of e.selections.ranges) { if (!s.isEmpty()) { return false; } }
	return true;
}

function copied(e: Editor): string {
	const wholeLines = allEmpty(e);
	let parts: Vec<string> = [];
	for (const s of e.selections.ranges) {
		parts.push(wholeLines ? e.doc.line(e.doc.lineOf(s.head)) : e.doc.slice(s.start(), s.end()));
	}
	const joined = parts.join("\n");
	return wholeLines ? joined + "\n" : joined;
}

function copy(e: Editor, cx: Context): void {
	cx.clip.write(copied(e));
}

function cut(e: Editor, cx: Context): void {
	cx.clip.write(copied(e));
	if (allEmpty(e)) { deleteEach(e, "", lineSpan); }
	else { e.replaceSelections(""); }
}

export function paste(e: Editor, pasted: string): void {
	const text = pasted.replaceAll("\r\n", "\n");
	const parts = text.split("\n");
	const count = e.selections.ranges.length;
	const lines = parts.length == count + 1 && parts[count] == "" ? parts.slice(0, count) : parts;
	if (count > 1 && lines.length == count) { e.replaceEach(lines); }
	else { e.replaceSelections(text); }
}

function addCursor(e: Editor, rows: int32): void {
	const ranges = e.selections.ranges;
	const from = rows < 0 ? ranges[0] : ranges[ranges.length - 1];
	const line = e.doc.lineOf(from.head) + rows;
	if (line < 0 || line >= e.doc.lineCount()) { return; }
	const goal = from.goal !== null ? from.goal as int32 : columnOf(e.doc, from.head);
	const head = offsetAtColumn(e.doc, line, goal);
	addPrimary(e, { anchor: head, head, goal });
}

function selectOccurrence(e: Editor, backwards: boolean, replace: boolean): void {
	const ranges = e.selections.ranges;
	const primary = e.selections.primaryRange();
	if (primary.isEmpty()) {
		const word = wordSpan(e.doc, primary.head);
		if (!word.isEmpty()) {
			replacePrimary(e, word);
			e.wordwiseNext = e.selections;
		}
		return;
	}
	const wordwise = e.wordwiseNext !== null
		&& e.selections.sameSelections(e.wordwiseNext as Selections);
	const q: Query = {
		text: e.doc.slice(primary.start(), primary.end()),
		caseSensitive: e.caseSensitive,
		wholeWord: wordwise,
	};
	const at = backwards ? prevMatch(e.doc, q, ranges[0].start()) :
		nextMatch(e.doc, q, ranges[ranges.length - 1].end());
	if (ranges.some((s: Sel): boolean => s.start() == at)) { return; }
	const found = span(at, at + q.text.byteLength);
	if (replace) { replacePrimary(e, found); }
	else { addPrimary(e, found); }
	if (wordwise) { e.wordwiseNext = e.selections; }
}

function selectAllOccurrences(e: Editor, cx: Context): void {
	const primary = e.selections.primaryRange();
	const s = primary.isEmpty() ? wordSpan(e.doc, primary.head) : primary;
	if (s.isEmpty()) { return; }
	const q: Query = {
		text: e.doc.slice(s.start(), s.end()),
		caseSensitive: e.caseSensitive,
		wholeWord: primary.isEmpty(),
	};
	const _n = e.selectAllMatches(q);
}

function selectLine(e: Editor, cx: Context): void {
	reselect(e, (s: Sel): Sel => {
		const [first, last] = linesOf(e.doc, s);
		return span(e.doc.lineStart(first), afterLine(e.doc, last));
	});
}

struct LineGroup {
	first: int32;
	last: int32;
	members: int32;
}

function lineGroups(e: Editor, touching: boolean): LineGroup[] {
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

function shiftEach(e: Editor, groups: LineGroup[], shifts: int32[]): Sel[] {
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

function commit(e: Editor, edits: Edit[], next: Sel[]): void {
	if (edits.length == 0) { return; }
	e.begin();
	const _applied = e.change(edits);
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function moveLines(e: Editor, down: boolean): void {
	const doc = e.doc;
	const groups = lineGroups(e, true);
	const edits: Edit[] = [];
	const shifts: int32[] = [];
	for (const g of groups) {
		const block = doc.slice(doc.lineStart(g.first), doc.lineEnd(g.last));
		if (down && g.last + 1 < doc.lineCount()) {
			const below = doc.line(g.last + 1);
			edits.push({
				from: doc.lineStart(g.first),
				to: doc.lineEnd(g.last + 1),
				text: below + "\n" + block,
			});
			shifts.push(below.byteLength + 1);
		} else if (!down && g.first > 0) {
			const above = doc.line(g.first - 1);
			edits.push({
				from: doc.lineStart(g.first - 1),
				to: doc.lineEnd(g.last),
				text: block + "\n" + above,
			});
			shifts.push(-(above.byteLength + 1));
		} else {
			shifts.push(0);
		}
	}
	commit(e, edits, shiftEach(e, groups, shifts));
}

function duplicateLines(e: Editor, up: boolean): void {
	const doc = e.doc;
	const groups = lineGroups(e, false);
	const edits: Edit[] = [];
	const shifts: int32[] = [];
	let delta = 0;
	for (const g of groups) {
		const block = doc.slice(doc.lineStart(g.first), doc.lineEnd(g.last));
		const grown = block.byteLength + 1;
		if (up) {
			const at = doc.lineEnd(g.last);
			edits.push({ from: at, to: at, text: "\n" + block });
			shifts.push(delta);
		} else {
			const at = doc.lineStart(g.first);
			edits.push({ from: at, to: at, text: block + "\n" });
			shifts.push(delta + grown);
		}
		delta += grown;
	}
	commit(e, edits, shiftEach(e, groups, shifts));
}

function deleteLines(e: Editor, cx: Context): void {
	const doc = e.doc;
	const groups = lineGroups(e, true);
	const edits: Edit[] = [];
	const columns: int32[] = [];
	let primary = 0;
	let i = 0;
	for (const g of groups) {
		columns.push(columnOf(doc, e.selections.ranges[i].head));
		if (e.selections.primary >= i) { primary = columns.length - 1; }
		i += g.members;
		if (g.last + 1 < doc.lineCount()) {
			edits.push({ from: doc.lineStart(g.first), to: doc.lineStart(g.last + 1), text: "" });
		} else {
			edits.push({ from: Math.max(0, doc.lineStart(g.first) - 1), to: doc.length(), text: "" });
		}
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let k = 0; k < applied.length; k++) {
		next.push(cursorAt(offsetAtColumn(doc, doc.lineOf(applied[k].from), columns[k])));
	}
	e.select({ ranges: next, primary });
	e.end();
}

function openLine(e: Editor, below: boolean): void {
	const doc = e.doc;
	const edits: Edit[] = [];
	const indents: int32[] = [];
	for (const s of e.selections.ranges) {
		const line = doc.lineOf(s.head);
		const indent = doc.slice(doc.lineStart(line), indentEnd(doc, line));
		indents.push(indent.byteLength);
		const at = below ? doc.lineEnd(line) : doc.lineStart(line);
		edits.push({ from: at, to: at, text: below ? "\n" + indent : indent + "\n" });
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let k = 0; k < applied.length; k++) {
		const c = applied[k];
		next.push(cursorAt(below ? c.from + c.inserted : c.from + indents[k]));
	}
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function commentRange(doc: Document, line: int32, marker: string): Sel {
	const from = indentEnd(doc, line);
	const bare = marker.trimEnd();
	const end = doc.lineEnd(line);
	if (from + bare.byteLength > end || doc.slice(from, from + bare.byteLength) != bare) {
		return cursorAt(from);
	}
	let to = from + bare.byteLength;
	for (let k = bare.byteLength; k < marker.byteLength && to < end; k++) {
		if (doc.byteAt(to) != marker.byteAt(k)) { break; }
		to += 1;
	}
	return span(from, to);
}

function toggleComments(e: Editor, cx: Context): void {
	if (e.lineComment === null) { return; }
	const marker = e.lineComment as string;
	const doc = e.doc;
	const edits: Edit[] = [];
	let lastLine = -1;
	for (const s of e.selections.ranges) {
		const [lineFirst, last] = linesOf(doc, s);
		const first = lineFirst == lastLine ? lineFirst + 1 : lineFirst;
		lastLine = last;
		if (first > last) { continue; }
		const ranges: Sel[] = [];
		let commented = 0;
		let uncommented = 0;
		for (let line = first; line <= last; line++) {
			const r = commentRange(doc, line, marker);
			const blank = first < last && indentEnd(doc, line) == doc.lineEnd(line);
			if (!blank) {
				if (r.isEmpty()) { uncommented += 1; } else { commented += 1; }
			}
			ranges.push(r);
		}
		if (uncommented == 0 && commented > 0) {
			for (const r of ranges) { edits.push({ from: r.start(), to: r.end(), text: "" }); }
			continue;
		}
		let column = ranges[0].start() - doc.lineStart(first);
		for (let line = first; line <= last; line++) {
			column = Math.min(column, ranges[line - first].start() - doc.lineStart(line));
		}
		for (let line = first; line <= last; line++) {
			const at = doc.lineStart(line) + column;
			edits.push({ from: at, to: at, text: marker });
		}
	}
	if (edits.length == 0) { return; }
	e.begin();
	const applied = e.change(edits);
	reselect(e, (s: Sel): Sel => {
		const start = mapThrough(s.start(), applied, Bias.Right);
		const end = s.isEmpty() ? start : Math.max(start, mapThrough(s.end(), applied, Bias.Left));
		return s.anchor <= s.head ? span(start, end) : span(end, start);
	});
	e.end();
}

struct CommentMarks {
	openFrom: int32;
	openTo: int32;
	closeFrom: int32;
	closeTo: int32;
}

function blockCommentAround(
	doc: Document,
	s: Sel,
	open: string,
	close: string,
): CommentMarks | null {
	const base = doc.lineStart(doc.lineOf(s.start()));
	const region = doc.slice(base, doc.lineEnd(doc.lineOf(s.end())));
	const start = s.start() - base;
	const end = s.end() - base;
	if (end < open.byteLength) { return null; }
	const opener = region.byteLastIndexOf(open, end - open.byteLength);
	if (opener < 0) { return null; }
	const closer = region.byteIndexOf(close, opener + open.byteLength);
	if (closer < 0) { return null; }
	const closed = closer + close.byteLength;
	const surrounds = opener <= start && closed >= end && start < closed;
	const holds = start <= opener && closed <= end &&
		region.byteSlice(start, opener).trim() == "" && region.byteSlice(closed, end).trim() == "";
	if (!surrounds && !holds) { return null; }
	let openTo = opener + open.byteLength;
	if (openTo < region.byteLength && region.byteAt(openTo) == " ".code) { openTo += 1; }
	let closeFrom = closer;
	if (closeFrom > openTo && region.byteAt(closeFrom - 1) == " ".code) { closeFrom -= 1; }
	return {
		openFrom: base + opener,
		openTo: base + openTo,
		closeFrom: base + closeFrom,
		closeTo: base + closed,
	};
}

function toggleBlockComments(e: Editor, cx: Context): void {
	if (e.blockComment === null) { return; }
	const marks = e.blockComment as BlockComment;
	const doc = e.doc;
	const ranges = e.selections.ranges;
	const edits: Edit[] = [];
	const wrapAt: int32[] = [];
	let lastTo = 0;
	for (const s of ranges) {
		const found = blockCommentAround(doc, s, marks.open.trimEnd(), marks.close.trimStart());
		const from = found !== null ? (found as CommentMarks).openFrom : s.start();
		wrapAt.push(found === null && from >= lastTo ? edits.length : -1);
		if (from < lastTo) { continue; }
		if (found !== null) {
			const m = found as CommentMarks;
			edits.push({ from: m.openFrom, to: m.openTo, text: "" });
			edits.push({ from: m.closeFrom, to: m.closeTo, text: "" });
			lastTo = m.closeTo;
		} else {
			edits.push({ from: s.start(), to: s.start(), text: marks.open });
			edits.push({ from: s.end(), to: s.end(), text: marks.close });
			lastTo = s.end();
		}
	}
	if (edits.length == 0) { return; }
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (let i = 0; i < ranges.length; i++) {
		const s = ranges[i];
		const k = wrapAt[i];
		if (k < 0) {
			const anchor = mapThrough(s.anchor, applied, Bias.Left);
			next.push(span(anchor, mapThrough(s.head, applied, Bias.Left)));
			continue;
		}
		const from = applied[k].from;
		const to = applied[k + 1].from + applied[k + 1].inserted;
		next.push(s.anchor <= s.head ? span(from, to) : span(to, from));
	}
	e.select({ ranges: next, primary: e.selections.primary });
	e.end();
}

function wordAround(doc: Document, at: int32): Sel {
	let from = at;
	while (from > 0 && isWordByte(doc.byteAt(from - 1))) { from -= 1; }
	let to = at;
	while (to < doc.length() && isWordByte(doc.byteAt(to))) { to += 1; }
	return span(from, to);
}

function replaceTargets(e: Editor, targets: Sel[], texts: string[], primary: int32): void {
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

function convertCase(e: Editor, convert: (text: string) => string): void {
	const targets: Sel[] = [];
	const texts: string[] = [];
	let changed = false;
	for (const s of e.selections.ranges) {
		const target = s.isEmpty() ? wordAround(e.doc, s.head) : s;
		const old = e.doc.slice(target.start(), target.end());
		const text = convert(old);
		changed = changed || text != old;
		targets.push(target);
		texts.push(text);
	}
	if (changed) { replaceTargets(e, targets, texts, e.selections.primary); }
}

function rewriteLineGroups(e: Editor, rewrite: (lines: string[]) => string[]): void {
	const doc = e.doc;
	const targets: Sel[] = [];
	const texts: string[] = [];
	let primary = 0;
	let i = 0;
	for (const g of lineGroups(e, true)) {
		const first = e.selections.ranges[i];
		if (e.selections.primary >= i) { primary = targets.length; }
		i += g.members;
		const from = doc.lineStart(g.first);
		const to = doc.lineEnd(g.last);
		targets.push(first.anchor <= first.head ? span(from, to) : span(to, from));
		texts.push(rewrite(doc.slice(from, to).split("\n")).join("\n"));
	}
	replaceTargets(e, targets, texts, primary);
}

function toEnclosingBracket(e: Editor, cx: Context): void {
	const doc = e.doc;
	reselect(e, (s: Sel): Sel => {
		const found = doc.enclosingBrackets(s.start(), s.end());
		if (found === null) { return s; }
		const p = found as BracketPair;
		const inside = s.start() > p.open && s.end() <= p.close;
		const onCloser = s.start() >= p.close && s.end() <= p.close + 1;
		if (onCloser) { return cursorAt(inside ? p.open + 1 : p.open); }
		return cursorAt(inside ? p.close : p.close + 1);
	});
}

function joinedRows(e: Editor): LineGroup[] {
	const groups: LineGroup[] = [];
	for (const s of e.selections.ranges) {
		const [first, last] = linesOf(e.doc, s);
		const until = Math.max(first, last - 1);
		const k = groups.length - 1;
		if (k >= 0 && first <= groups[k].last + 1) {
			groups[k] = {
				first: groups[k].first,
				last: Math.max(until, groups[k].last),
				members: groups[k].members + 1,
			};
		} else {
			groups.push({ first, last: until, members: 1 });
		}
	}
	return groups;
}

function joinEdit(doc: Document, line: int32, marker: string | null): Edit {
	const below = line + 1;
	let to = indentEnd(doc, below);
	if (marker !== null && !commentRange(doc, line, marker as string).isEmpty()) {
		to = commentRange(doc, below, marker as string).end();
	}
	return { from: doc.lineEnd(line), to, text: to < doc.lineEnd(below) ? " " : "" };
}

function joinLines(e: Editor, cx: Context): void {
	const doc = e.doc;
	const edits: Edit[] = [];
	const carets: int32[] = [];
	let primary = 0;
	let i = 0;
	for (const g of joinedRows(e)) {
		carets.push(doc.lineEnd(g.last));
		if (e.selections.primary >= i) { primary = carets.length - 1; }
		i += g.members;
		for (let line = g.first; line <= g.last && line + 1 < doc.lineCount(); line++) {
			edits.push(joinEdit(doc, line, e.lineComment));
		}
	}
	e.begin();
	const applied = e.change(edits);
	const next: Sel[] = [];
	for (const at of carets) { next.push(cursorAt(mapThrough(at, applied, Bias.Left))); }
	e.select({ ranges: next, primary });
	e.end();
}

function cancel(e: Editor, cx: Context): void {
	if (e.selections.ranges.length > 1) {
		e.select({ ranges: [e.oldestRange()], primary: 0 });
		return;
	}
	const s = e.selections.primaryRange();
	if (!s.isEmpty()) { e.select(single(s.head)); }
}

export function commands(): Map<string, Command> {
	const table = new Map<string, Command>();
	const addMotion = (name: string, selectName: string, motion: Motion): void => {
		table.set(name, (e: Editor, cx: Context): void => { motion(e, cx, false); });
		table.set(selectName, (e: Editor, cx: Context): void => { motion(e, cx, true); });
	};
	addMotion("left", "selectLeft", step(prevCluster, true));
	addMotion("right", "selectRight", step(nextCluster, false));
	addMotion("up", "selectUp", byRows(-1));
	addMotion("down", "selectDown", byRows(1));
	addMotion("pageUp", "selectPageUp", byPages(-1));
	addMotion("pageDown", "selectPageDown", byPages(1));
	addMotion("wordLeft", "selectWordLeft", jump(wordLeft));
	addMotion("wordRight", "selectWordRight", jump(wordRight));
	addMotion("home", "selectHome", toRowStart);
	addMotion("end", "selectEnd", toRowEnd);
	addMotion("docStart", "selectDocStart", jump(docStart));
	addMotion("docEnd", "selectDocEnd", jump(docEnd));
	addMotion("subwordLeft", "selectSubwordLeft", jump(subwordLeft));
	addMotion("subwordRight", "selectSubwordRight", jump(subwordRight));
	table.set("selectAll", (e: Editor, cx: Context): void => {
		e.select({ ranges: [span(0, e.doc.length())], primary: 0 });
	});
	table.set("selectLine", selectLine);
	const occurrence = (backwards: boolean, replace: boolean): Command =>
		(e: Editor, cx: Context): void => { selectOccurrence(e, backwards, replace); };
	table.set("selectNextOccurrence", occurrence(false, false));
	table.set("selectPreviousOccurrence", occurrence(true, false));
	table.set("skipToNextOccurrence", occurrence(false, true));
	table.set("selectAllOccurrences", selectAllOccurrences);
	table.set("moveToEnclosingBracket", toEnclosingBracket);
	table.set("addCursorAbove", (e: Editor, cx: Context): void => { addCursor(e, -1); });
	table.set("addCursorBelow", (e: Editor, cx: Context): void => { addCursor(e, 1); });
	table.set("collapse", cancel);
	table.set("undoSelection", (e: Editor, cx: Context): void => { e.undoSelection(); });
	table.set("redoSelection", (e: Editor, cx: Context): void => { e.redoSelection(); });
	const scroll = (lines: int32, pages: int32): Command => (e: Editor, cx: Context): void => {
		cx.scrollRows(lines + pages * cx.pageRows());
	};
	table.set("scrollLineUp", scroll(-1, 0));
	table.set("scrollLineDown", scroll(1, 0));
	table.set("scrollPageUp", scroll(0, -1));
	table.set("scrollPageDown", scroll(0, 1));
	table.set("newline", newline);
	table.set("newlineBelow", (e: Editor, cx: Context): void => { openLine(e, true); });
	table.set("newlineAbove", (e: Editor, cx: Context): void => { openLine(e, false); });
	table.set("moveLineUp", (e: Editor, cx: Context): void => { moveLines(e, false); });
	table.set("moveLineDown", (e: Editor, cx: Context): void => { moveLines(e, true); });
	table.set("duplicateLineUp", (e: Editor, cx: Context): void => { duplicateLines(e, true); });
	table.set("duplicateLineDown", (e: Editor, cx: Context): void => { duplicateLines(e, false); });
	table.set("deleteLine", deleteLines);
	table.set("joinLines", joinLines);
	table.set("toggleComments", toggleComments);
	table.set("toggleBlockComments", toggleBlockComments);
	const caseBy = (convert: (text: string) => string): Command =>
		(e: Editor, cx: Context): void => { convertCase(e, convert); };
	const wordCase = (style: WordCase): Command =>
		caseBy((text: string): string => toWordCase(text, style));
	table.set("convertToUpperCase", caseBy((text: string): string => text.toUpperCase()));
	table.set("convertToLowerCase", caseBy((text: string): string => text.toLowerCase()));
	table.set("convertToTitleCase", wordCase(WordCase.Title));
	table.set("convertToSnakeCase", wordCase(WordCase.Snake));
	table.set("convertToKebabCase", wordCase(WordCase.Kebab));
	table.set("convertToUpperCamelCase", wordCase(WordCase.UpperCamel));
	table.set("convertToLowerCamelCase", wordCase(WordCase.LowerCamel));
	table.set("convertToOppositeCase", caseBy(oppositeCase));
	table.set("toggleCase", caseBy(toggledCase));
	const linesBy = (rewrite: (lines: string[]) => string[]): Command =>
		(e: Editor, cx: Context): void => { rewriteLineGroups(e, rewrite); };
	const sorting = (ignoreCase: boolean): Command =>
		linesBy((lines: string[]): string[] => sortedLines(lines, ignoreCase));
	const unique = (ignoreCase: boolean): Command =>
		linesBy((lines: string[]): string[] => uniqueLines(lines, ignoreCase));
	table.set("sortLinesCaseSensitive", sorting(false));
	table.set("sortLinesCaseInsensitive", sorting(true));
	table.set("uniqueLinesCaseSensitive", unique(false));
	table.set("uniqueLinesCaseInsensitive", unique(true));
	table.set("reverseLines", linesBy(reversedLines));
	table.set("tab", tab);
	table.set("outdent", outdent);
	table.set("indent", (e: Editor, cx: Context): void => { indent(e); });
	table.set("backspace", (e: Editor, cx: Context): void => {
		deleteEach(e, "delete", (doc: Document, at: int32): Sel => {
			const pair = pairAround(e, at);
			if (pair !== null) { return pair as Sel; }
			const to = Math.min(prevCluster(doc, at), indentStopBefore(e, at));
			return span(at, cx.folds.clipped(doc, to, false));
		});
	});
	table.set("delete", deleteToward("delete", nextCluster));
	table.set("deleteWordLeft", deleteToward("", wordLeft));
	table.set("deleteWordRight", deleteToward("", wordRight));
	table.set("deleteSubwordLeft", deleteToward("", subwordLeft));
	table.set("deleteSubwordRight", deleteToward("", subwordRight));
	table.set("undo", (e: Editor, cx: Context): void => { e.undo(); });
	table.set("redo", (e: Editor, cx: Context): void => { e.redo(); });
	table.set("copy", copy);
	table.set("cut", cut);
	table.set("toggleWrap", (e: Editor, cx: Context): void => { cx.toggleWrap(); });
	table.set("fold", (e: Editor, cx: Context): void => { const _folded = cx.folds.fold(e); });
	table.set("foldRecursive", (e: Editor, cx: Context): void => { const _folded = cx.folds.foldRecursive(e); });
	table.set("foldAll", (e: Editor, cx: Context): void => { const _folded = cx.folds.foldAll(e); });
	table.set("unfoldLines", (e: Editor, cx: Context): void => { const _opened = cx.folds.unfoldLines(e); });
	table.set("unfoldRecursive", (e: Editor, cx: Context): void => { const _opened = cx.folds.unfoldRecursive(e); });
	table.set("unfoldAll", (e: Editor, cx: Context): void => { const _opened = cx.folds.unfoldAll(e); });
	table.set("toggleFold", (e: Editor, cx: Context): void => { const _toggled = cx.folds.toggleFold(e); });
	for (let level = 1; level <= 9; level++) { table.set(`foldAtLevel${level}`, foldingTo(level)); }
	table.set("save", (e: Editor, cx: Context): void => {
		const _skipped = acceptLater(e, savedEdits(e.doc, e.trimOnSave, e.finalNewlineOnSave), e.doc.version(), "");
		if (cx.save(e.doc.fileText()) === null) { e.markSaved(); }
	});
	table.set("find", (e: Editor, cx: Context): void => { cx.findBar(false); });
	table.set("goToLine", (e: Editor, cx: Context): void => { cx.goToLine(); });
	table.set("replace", (e: Editor, cx: Context): void => { cx.findBar(true); });
	table.set("findNext", (e: Editor, cx: Context): void => {
		if (!cx.workspace.stepSearch(true)) { cx.findAgain(false); }
	});
	table.set("findPrev", (e: Editor, cx: Context): void => {
		if (!cx.workspace.stepSearch(false)) { cx.findAgain(true); }
	});
	table.set("hover", (e: Editor, cx: Context): void => { cx.hover(); });
	table.set("goToDefinition", (e: Editor, cx: Context): void => { cx.goTo(Seek.Definitions); });
	table.set("goToTypeDefinition", (e: Editor, cx: Context): void => { cx.goTo(Seek.TypeDefinitions); });
	table.set("goToImplementation", (e: Editor, cx: Context): void => { cx.goTo(Seek.Implementations); });
	table.set("goToDeclaration", (e: Editor, cx: Context): void => { cx.goTo(Seek.Declarations); });
	table.set("nextDiagnostic", (e: Editor, cx: Context): void => { cx.goToDiagnostic(true); });
	table.set("prevDiagnostic", (e: Editor, cx: Context): void => { cx.goToDiagnostic(false); });
	table.set("showCompletions", (e: Editor, cx: Context): void => { cx.showCompletions(); });
	table.set("completionPrevious", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.Previous); });
	table.set("completionNext", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.Next); });
	table.set("completionFirst", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.First); });
	table.set("completionLast", (e: Editor, cx: Context): void => { cx.completionMenu(MenuMove.Last); });
	table.set("confirmCompletion", (e: Editor, cx: Context): void => { cx.confirmCompletion(null); });
	table.set("confirmCompletionReplace", (e: Editor, cx: Context): void => { cx.confirmCompletion(true); });
	table.set("hideCompletions", (e: Editor, cx: Context): void => { cx.hideCompletions(); });
	table.set("showSignatureHelp", (e: Editor, cx: Context): void => { cx.showSignatureHelp(); });
	table.set("signaturePrevious", (e: Editor, cx: Context): void => { cx.cycleSignature(false); });
	table.set("signatureNext", (e: Editor, cx: Context): void => { cx.cycleSignature(true); });
	table.set("hideSignatureHelp", (e: Editor, cx: Context): void => { cx.hideSignatureHelp(); });
	table.set("format", (e: Editor, cx: Context): void => { cx.format(false); });
	table.set("formatSelections", (e: Editor, cx: Context): void => { cx.format(true); });
	table.set("rename", (e: Editor, cx: Context): void => { cx.rename(); });
	table.set("findReferences", (e: Editor, cx: Context): void => { cx.findReferences(); });
	table.set("listPrevious", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.Previous); });
	table.set("listNext", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.Next); });
	table.set("listFirst", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.First); });
	table.set("listLast", (e: Editor, cx: Context): void => { cx.moveList(MenuMove.Last); });
	table.set("confirmList", (e: Editor, cx: Context): void => { cx.confirmList(); });
	table.set("hideList", (e: Editor, cx: Context): void => { cx.hideList(); });
	table.set("codeActions", (e: Editor, cx: Context): void => { cx.codeActions(); });
	table.set("toggleInlayHints", (e: Editor, cx: Context): void => { cx.toggleInlayHints(); });
	table.set("outline", (e: Editor, cx: Context): void => { cx.outline(); });
	table.set("palette", (e: Editor, cx: Context): void => { cx.palette(); });
	table.set("quickOpen", (e: Editor, cx: Context): void => { cx.workspace.quickOpen(); });
	table.set("projectSearch", (e: Editor, cx: Context): void => { cx.workspace.projectSearch(); });
	table.set("projectSymbols", (e: Editor, cx: Context): void => { cx.workspace.projectSymbols(); });
	table.set("projectDiagnostics", (e: Editor, cx: Context): void => { cx.workspace.projectDiagnostics(); });
	table.set("closeTab", (e: Editor, cx: Context): void => { cx.workspace.closeTab(); });
	table.set("reopenClosedTab", (e: Editor, cx: Context): void => { cx.workspace.reopenClosed(); });
	table.set("reloadFile", (e: Editor, cx: Context): void => { cx.workspace.reloadFile(); });
	table.set("nextTab", (e: Editor, cx: Context): void => { cx.workspace.stepTab(true); });
	table.set("previousTab", (e: Editor, cx: Context): void => { cx.workspace.stepTab(false); });
	table.set("activateTab1", (e: Editor, cx: Context): void => { cx.workspace.activateTab(0); });
	table.set("activateTab2", (e: Editor, cx: Context): void => { cx.workspace.activateTab(1); });
	table.set("activateTab3", (e: Editor, cx: Context): void => { cx.workspace.activateTab(2); });
	table.set("activateTab4", (e: Editor, cx: Context): void => { cx.workspace.activateTab(3); });
	table.set("activateTab5", (e: Editor, cx: Context): void => { cx.workspace.activateTab(4); });
	table.set("activateTab6", (e: Editor, cx: Context): void => { cx.workspace.activateTab(5); });
	table.set("activateTab7", (e: Editor, cx: Context): void => { cx.workspace.activateTab(6); });
	table.set("activateTab8", (e: Editor, cx: Context): void => { cx.workspace.activateTab(7); });
	table.set("activateTab9", (e: Editor, cx: Context): void => { cx.workspace.activateTab(8); });
	table.set("lastTab", (e: Editor, cx: Context): void => { cx.workspace.activateTab(-1); });
	table.set("switchTabs", (e: Editor, cx: Context): void => { cx.workspace.switchTabs(false); });
	table.set("switchTabsBack", (e: Editor, cx: Context): void => { cx.workspace.switchTabs(true); });
	table.set("goBack", (e: Editor, cx: Context): void => { cx.navigate(true); });
	table.set("goForward", (e: Editor, cx: Context): void => { cx.navigate(false); });
	table.set("expandSelection", (e: Editor, cx: Context): void => { cx.expander.grow(e); });
	table.set("shrinkSelection", (e: Editor, cx: Context): void => { cx.expander.shrink(e); });
	table.set("paste", (e: Editor, cx: Context): void => {
		cx.clip.read((text: string): void => { paste(e, text); });
	});
	return table;
}

export struct Gesture {
	origin: Sel;
	clicks: int32;
}

function unitOf(doc: Document, offset: int32, clicks: int32): Sel {
	return match (clicks) {
		2 => wordSpan(doc, offset),
		_ when clicks >= 3 => lineSpan(doc, offset),
		_ => cursorAt(offset),
	};
}

export function press(
	e: Editor,
	offset: int32,
	clicks: int32,
	extend: boolean,
	add: boolean,
): Gesture {
	const anchor = e.selections.primaryRange().anchor;
	if (extend) {
		replacePrimary(e, span(anchor, offset));
		return { origin: cursorAt(anchor), clicks: 1 };
	}
	const unit = unitOf(e.doc, offset, clicks);
	if (add) { addPrimary(e, unit); }
	else { e.select({ ranges: [unit], primary: 0 }); }
	return { origin: unit, clicks };
}

export function drag(e: Editor, g: Gesture, offset: int32): void {
	const unit = unitOf(e.doc, offset, g.clicks);
	const forward = unit.end() >= g.origin.end();
	const anchor = forward ? g.origin.start() : g.origin.end();
	replacePrimary(e, span(anchor, forward ? unit.end() : unit.start()));
}

function editorAt(text: string, offsets: Span<int32>): Editor {
	const e = new Editor(new Document(text));
	const ranges: Sel[] = [];
	for (const o of offsets) { ranges.push(cursorAt(o)); }
	e.select({ ranges, primary: 0 });
	return e;
}

when (testBuild) {
	import { completionKeymap, defaultKeymap, signatureKeymap } from "../input/keymap";

	test "every binding names a command" {
		const table = commands();
		const missing: string[] = [];
		for (const name of [...defaultKeymap().commands(), ...completionKeymap().commands(), ...signatureKeymap(true).commands()]) {
			if (!table.has(name)) { missing.push(name); }
		}
		assert missing.length == 0;
	}
}

function heads(e: Editor): string {
	const parts: string[] = [];
	for (const s of e.selections.ranges) {
		parts.push(s.isEmpty() ? `${s.head}` : `${s.anchor}-${s.head}`);
	}
	return parts.join(",");
}

function runner(
	saved: string[] = [],
	refusal: string | null = null,
	scrolled: int32[] = [],
): (e: Editor, name: string) => void {
	const table = commands();
	let clipboard = "";
	let wrap = 0;
	const cx: Context = {
		pageRows: (): int32 => 2,
		wrapWidth: (): int32 => wrap,
		toggleWrap: (): void => { wrap = wrap == 0 ? 8 : 0; },
		clip: {
			write: (text: string): void => { clipboard = text; },
			read: (done: (text: string) => void): void => { done(clipboard); },
		},
		save: (text: string): string | null => {
			saved.push(text);
			return refusal;
		},
		findBar: (replace: boolean): void => {},
		goToLine: (): void => {},
		findAgain: (backwards: boolean): void => {},
		hover: (): void => {},
		goTo: (seek: Seek): void => {},
		goToDiagnostic: (forward: boolean): void => {},
		showCompletions: (): void => {},
		completionMenu: (move: MenuMove): void => {},
		confirmCompletion: (replace: boolean | null): void => {},
		hideCompletions: (): void => {},
		showSignatureHelp: (): void => {},
		cycleSignature: (forward: boolean): void => {},
		hideSignatureHelp: (): void => {},
		format: (selections: boolean): void => {},
		rename: (): void => {},
		findReferences: (): void => {},
		moveList: (move: MenuMove): void => {},
		confirmList: (): void => {},
		hideList: (): void => {},
		codeActions: (): void => {},
		toggleInlayHints: (): void => {},
		outline: (): void => {},
		palette: (): void => {},
		workspace: noWorkspace(),
		navigate: (back: boolean): void => {},
		expander: new Expander(null),
		folds: new Folds(null),
		scrollRows: (rows: int32): void => { scrolled.push(rows); },
	};
	return (e: Editor, name: string): void => {
		const command = table.get(name);
		if (command === undefined) { throw new Error(`no command ${name}`); }
		command(e, cx);
	};
}

test "left and right step clusters and collapse a selection first" {
	const run = runner();
	const e = editorAt("a😀b", [1]);
	run(e, "right");
	assert heads(e) == "5";
	run(e, "selectLeft");
	assert heads(e) == "5-1";
	run(e, "right");
	assert heads(e) == "5";
}

test "up and down keep the goal column across a short line" {
	const run = runner();
	const e = editorAt("abcdef\nab\nabcdef", [5]);
	run(e, "down");
	assert heads(e) == "9";
	run(e, "down");
	assert heads(e) == "15";
	run(e, "up");
	run(e, "up");
	assert heads(e) == "5";
	run(e, "up");
	assert heads(e) == "0";
}

test "up and down move by wrapped rows and keep the cell within the row" {
	const run = runner();
	const e = editorAt("one two three four\nab", [2]);
	run(e, "toggleWrap");
	run(e, "down");
	assert heads(e) == "10";
	run(e, "down");
	assert heads(e) == "16";
	run(e, "down");
	assert heads(e) == "21";
	run(e, "up");
	run(e, "up");
	assert heads(e) == "10";
	run(e, "toggleWrap");
	run(e, "up");
	assert heads(e) == "0";
}

test "a newline keeps the indent before the cursor" {
	const run = runner();
	const e = editorAt("\t  code", [5]);
	run(e, "newline");
	assert e.doc.text() == "\t  co\n\t  de";
	assert heads(e) == "9";
}

test "a newline between brackets opens an indented line above the closer, as one step" {
	const run = runner();
	const e = editorAt("\tif (x) {}", [9]);
	run(e, "newline");
	assert e.doc.text() == "\tif (x) {\n\t\t\n\t}";
	assert heads(e) == "12";
	run(e, "undo");
	assert e.doc.text() == "\tif (x) {}";
	const spaced = editorAt("f( a )", [3]);
	run(spaced, "newline");
	assert spaced.doc.text() == "f(\n\ta )";
	const tight = editorAt("[ ]", [1]);
	run(tight, "newline");
	assert tight.doc.text() == "[\n\t\n]";
	assert heads(tight) == "3";
	const unclosed = editorAt("call(", [5]);
	run(unclosed, "newline");
	assert unclosed.doc.text() == "call(\n\t";
	const mismatched = editorAt("(]", [1]);
	run(mismatched, "newline");
	assert mismatched.doc.text() == "(\n\t]";
}

test "a newline in a line comment continues it, only after the marker" {
	const run = runner();
	const e = editorAt("\t// note", [8]);
	e.lineComment = "// ";
	run(e, "newline");
	assert e.doc.text() == "\t// note\n\t// ";
	assert heads(e) == "13";
	const before = editorAt("// x", [0]);
	before.lineComment = "// ";
	run(before, "newline");
	assert before.doc.text() == "\n// x";
	const plain = editorAt("// x", [4]);
	run(plain, "newline");
	assert plain.doc.text() == "// x\n";
}

test "a newline over a selection or on a block comment opener that starts like the marker does not continue it" {
	const run = runner();
	const e = editorAt("// note", [0]);
	e.lineComment = "// ";
	e.select({ ranges: [span(3, 5)], primary: 0 });
	run(e, "newline");
	assert e.doc.text() == "// \nte";
	const lua = editorAt("--[[ x", [6]);
	lua.lineComment = "-- ";
	lua.blockComment = { open: "--[[ ", close: " ]]" };
	run(lua, "newline");
	assert lua.doc.text() == "--[[ x\n";
}

function docEditor(text: string, at: int32, open: string): Editor {
	const e = editorAt(text, [at]);
	e.lineComment = "// ";
	e.blockComment = { open: "/* ", close: " */" };
	e.docComment = { open, prefix: "* ", close: "*/" };
	return e;
}

test "a newline inside a doc comment continues the star, after its opener too, aligned under the opener's star" {
	const run = runner();
	const middle = docEditor("\t/**\n\t * a\n\t */", 10, "/**");
	run(middle, "newline");
	assert middle.doc.text() == "\t/**\n\t * a\n\t * \n\t */" && heads(middle) == "15";
	const opening = docEditor("\t/**", 4, "/**");
	run(opening, "newline");
	assert opening.doc.text() == "\t/**\n\t * " && heads(opening) == "9";
	const c = docEditor("/* x", 4, "/*");
	run(c, "newline");
	assert c.doc.text() == "/* x\n * ";
	const single = docEditor("/* x", 4, "/**");
	run(single, "newline");
	assert single.doc.text() == "/* x\n";
}

test "a newline between a doc opener and its closer puts the closer on its own line under the star" {
	const run = runner();
	const shut = docEditor("/***/", 3, "/**");
	run(shut, "newline");
	assert shut.doc.text() == "/**\n * \n */" && heads(shut) == "7";
	const spaced = docEditor("/** a */", 5, "/**");
	run(spaced, "newline");
	assert spaced.doc.text() == "/** a\n * \n */" && heads(spaced) == "9";
}

test "a newline before the star, outside a comment, or after the closer does not continue the star" {
	const run = runner();
	const before = docEditor("/**\n * a\n */", 5, "/**");
	run(before, "newline");
	assert before.doc.text() == "/**\n\n * a\n */";
	const outside = docEditor("x\n * y", 6, "/**");
	run(outside, "newline");
	assert outside.doc.text() == "x\n * y\n ";
	const closed = docEditor("/* a */\n * y", 12, "/**");
	run(closed, "newline");
	assert closed.doc.text() == "/* a */\n * y\n ";
	const after = docEditor("\t/**\n\t * a\n\t */", 15, "/**");
	run(after, "newline");
	assert after.doc.text() == "\t/**\n\t * a\n\t */\n\t" && heads(after) == "17";
}

test "backspace in the indent of a space-indented line deletes back to the previous indent stop" {
	const run = runner();
	const e = editorAt("        x", [8]);
	e.indent = "    ";
	run(e, "backspace");
	assert e.doc.text() == "    x" && heads(e) == "4";
	const odd = editorAt("      x", [6]);
	odd.indent = "    ";
	run(odd, "backspace");
	assert odd.doc.text() == "    x" && heads(odd) == "4";
	const tabbed = editorAt("      x", [6]);
	run(tabbed, "backspace");
	assert tabbed.doc.text() == "    x";
	const inside = editorAt("        x", [6]);
	inside.indent = "    ";
	run(inside, "backspace");
	assert inside.doc.text() == "      x" && heads(inside) == "4";
}

test "backspace on a tab-indented line, past the indent or at a line start deletes one cluster" {
	const run = runner();
	const tabs = editorAt("\t\tx", [2]);
	tabs.indent = "    ";
	run(tabs, "backspace");
	assert tabs.doc.text() == "\tx";
	const mixed = editorAt("\t  x", [3]);
	mixed.indent = "    ";
	run(mixed, "backspace");
	assert mixed.doc.text() == "\t x";
	const spaceFirst = editorAt("  \tx", [3]);
	spaceFirst.indent = "    ";
	run(spaceFirst, "backspace");
	assert spaceFirst.doc.text() == "x";
	const past = editorAt("    a   b", [8]);
	past.indent = "    ";
	run(past, "backspace");
	assert past.doc.text() == "    a  b";
	const start = editorAt("a\n    b", [2]);
	start.indent = "    ";
	run(start, "backspace");
	assert start.doc.text() == "a    b";
}

test "backspace to indent stops at several cursors is one step" {
	const run = runner();
	const e = editorAt("    a\n      b", [4, 12]);
	e.indent = "  ";
	run(e, "backspace");
	assert e.doc.text() == "  a\n    b" && heads(e) == "2,8";
	run(e, "undo");
	assert e.doc.text() == "    a\n      b";
}

test "a newline at the end of the indent moves the indent down with the line" {
	const run = runner();
	const e = editorAt("\t\tx", [2]);
	run(e, "newline");
	assert e.doc.text() == "\n\t\tx";
	assert heads(e) == "3";
	const two = editorAt("\ta\n\tb", [1, 4]);
	run(two, "newline");
	assert two.doc.text() == "\n\ta\n\n\tb";
	assert heads(two) == "2,6";
}

test "backspace at several cursors deletes one cluster each and is one step" {
	const run = runner();
	const e = editorAt("a😀\nb😀", [5, 11]);
	run(e, "backspace");
	assert e.doc.text() == "a\nb";
	assert heads(e) == "1,3";
	run(e, "undo");
	assert e.doc.text() == "a😀\nb😀";
}

test "deleting words at cursors in one word merges into one cursor" {
	const run = runner();
	const e = editorAt("hello world", [2, 4]);
	run(e, "deleteWordLeft");
	assert e.doc.text() == "o world";
	assert heads(e) == "0";
}

test "tab over lines indents each line once and outdent takes it back" {
	const run = runner();
	const e = editorAt("a\nb\nc", [0]);
	e.select({ ranges: [span(0, 3)], primary: 0 });
	run(e, "tab");
	assert e.doc.text() == "\ta\n\tb\nc";
	assert heads(e) == "0-5";
	run(e, "outdent");
	assert e.doc.text() == "a\nb\nc";
}

test "copy with no selection takes the line and paste spreads lines over cursors" {
	const run = runner();
	const e = editorAt("one\ntwo", [1]);
	run(e, "copy");
	run(e, "docEnd");
	run(e, "newline");
	run(e, "paste");
	assert e.doc.text() == "one\ntwo\none\n";
	const m = editorAt("x\ny", [1, 3]);
	paste(m, "A\nB");
	assert m.doc.text() == "xA\nyB";
	const w = editorAt("x\ny", [1, 3]);
	paste(w, "A\r\nB\r\n");
	assert w.doc.text() == "xA\nyB";
	assert heads(w) == "2,5";
}

test "save hands over the file text with the line ending the file had" {
	const saved: string[] = [];
	const run = runner(saved);
	const e = editorAt("a\r\nb", [1]);
	run(e, "newline");
	run(e, "save");
	assert saved.length == 1;
	assert saved[0] == "a\r\n\r\nb\r\n";
}

test "a save trims trailing whitespace and ends the file with one newline, undone in one step" {
	const saved: string[] = [];
	const run = runner(saved);
	const e = editorAt("a  \nb\t\n\n\n", [1]);
	run(e, "save");
	assert saved[0] == "a\nb\n";
	assert e.doc.text() == "a\nb\n";
	assert heads(e) == "1";
	assert !e.isDirty();
	run(e, "undo");
	assert e.doc.text() == "a  \nb\t\n\n\n";
}

test "a save with the save-time edits turned off writes the text as it is" {
	const saved: string[] = [];
	const e = editorAt("a  \nb", [1]);
	e.trimOnSave = false;
	e.finalNewlineOnSave = false;
	runner(saved)(e, "save");
	assert saved[0] == "a  \nb";
}

test "a save leaves the editor clean only when the file was written" {
	const e = editorAt("a", [1]);
	runner([], "disk full")(e, "newline");
	runner([], "disk full")(e, "save");
	assert e.isDirty();
	runner()(e, "save");
	assert !e.isDirty();
}

test "typed letters undo as one word" {
	const run = runner();
	const e = editorAt("", [0]);
	insertText(e, "a");
	insertText(e, "b");
	run(e, "newline");
	insertText(e, "c");
	run(e, "undo");
	assert e.doc.text() == "ab\n";
	run(e, "undo");
	assert e.doc.text() == "ab";
	run(e, "undo");
	assert e.doc.text() == "";
}

test "the caret goes to the other end of the pair around it" {
	const run = runner();
	const e = editorAt("f(a[b]c)", [2]);
	run(e, "moveToEnclosingBracket");
	assert heads(e) == "7";
	run(e, "moveToEnclosingBracket");
	assert heads(e) == "2";
	e.select(single(8));
	run(e, "moveToEnclosingBracket");
	assert heads(e) == "1";
	run(e, "moveToEnclosingBracket");
	assert heads(e) == "8";
	e.select(single(0));
	run(e, "moveToEnclosingBracket");
	assert heads(e) == "0";
}

test "next occurrence selects the word, then the next match, wrapping" {
	const run = runner();
	const e = editorAt("foo bar foo foo", [9]);
	run(e, "selectNextOccurrence");
	assert heads(e) == "8-11";
	run(e, "selectNextOccurrence");
	assert heads(e) == "8-11,12-15";
	run(e, "selectNextOccurrence");
	assert heads(e) == "0-3,8-11,12-15";
	assert e.selections.primary == 0;
}

test "next occurrence from a caret takes whole words, ASCII case aside" {
	const run = runner();
	const e = editorAt("foo food Foo foo", [1]);
	run(e, "selectNextOccurrence");
	run(e, "selectNextOccurrence");
	assert heads(e) == "0-3,9-12";
	run(e, "selectNextOccurrence");
	assert heads(e) == "0-3,9-12,13-16";
}

test "next occurrence from a selection takes any match" {
	const run = runner();
	const e = editorAt("foo food", [0]);
	e.select({ ranges: [span(0, 3)], primary: 0 });
	run(e, "selectNextOccurrence");
	assert heads(e) == "0-3,4-7";
}

test "all occurrences from a caret select every whole word" {
	const run = runner();
	const e = editorAt("ab abc ab", [7]);
	run(e, "selectAllOccurrences");
	assert heads(e) == "0-2,7-9";
	assert e.selections.primary == 1;
}

test "a line comment goes after the indent and comes back off" {
	const run = runner();
	const e = editorAt("fn {\n\tb();\n}", [7]);
	e.lineComment = "// ";
	run(e, "toggleComments");
	assert e.doc.text() == "fn {\n\t// b();\n}";
	assert heads(e) == "10";
	run(e, "toggleComments");
	assert e.doc.text() == "fn {\n\tb();\n}";
	assert heads(e) == "7";
}

test "a commented block takes one column, blank lines included" {
	const run = runner();
	const e = editorAt("{\n\t\ta();\n\n\tc();\n}", [0]);
	e.lineComment = "// ";
	e.select({ ranges: [span(4, 15)], primary: 0 });
	run(e, "toggleComments");
	assert e.doc.text() == "{\n// \t\ta();\n// \n// \tc();\n}";
	assert heads(e) == "7-24";
	run(e, "toggleComments");
	assert e.doc.text() == "{\n\t\ta();\n\n\tc();\n}";
}

test "uncommenting takes the marker and at most its one space" {
	const run = runner();
	const e = editorAt("//b();\n// c();\n//  d();\nx", [0]);
	e.lineComment = "// ";
	e.select({ ranges: [span(0, 24)], primary: 0 });
	run(e, "toggleComments");
	assert e.doc.text() == "b();\nc();\n d();\nx";
}

test "a selection ending at a line start leaves that line alone, and no marker means no change" {
	const run = runner();
	const e = editorAt("a\nb\n", [0]);
	e.lineComment = "# ";
	e.select({ ranges: [span(0, 2)], primary: 0 });
	run(e, "toggleComments");
	assert e.doc.text() == "# a\nb\n";
	e.lineComment = null;
	run(e, "toggleComments");
	assert e.doc.text() == "# a\nb\n";
}

test "lines move up and down with their selections, and stop at the ends" {
	const run = runner();
	const e = editorAt("a\nbb\nc", [3]);
	run(e, "moveLineUp");
	assert e.doc.text() == "bb\na\nc";
	assert heads(e) == "1";
	run(e, "moveLineUp");
	assert e.doc.text() == "bb\na\nc";
	run(e, "moveLineDown");
	run(e, "moveLineDown");
	assert e.doc.text() == "a\nc\nbb";
	assert heads(e) == "5";
	run(e, "undo");
	assert e.doc.text() == "a\nbb\nc";
}

test "a block of selected lines moves as one" {
	const run = runner();
	const e = editorAt("a\nb\nc\nd", [2, 4]);
	run(e, "moveLineDown");
	assert e.doc.text() == "a\nd\nb\nc";
	assert heads(e) == "4,6";
}

test "duplicating down moves the cursor onto the copy, duplicating up keeps it" {
	const run = runner();
	const e = editorAt("ab\ncd", [1]);
	run(e, "duplicateLineDown");
	assert e.doc.text() == "ab\nab\ncd";
	assert heads(e) == "4";
	run(e, "duplicateLineUp");
	assert e.doc.text() == "ab\nab\nab\ncd";
	assert heads(e) == "4";
}

test "cursors on neighbouring lines duplicate their own lines" {
	const run = runner();
	const e = editorAt("a\nb", [0, 2]);
	run(e, "duplicateLineDown");
	assert e.doc.text() == "a\na\nb\nb";
	assert heads(e) == "2,6";
}

test "deleting a line keeps the column on the line that takes its place" {
	const run = runner();
	const e = editorAt("ab\ncd\nef", [1]);
	run(e, "deleteLine");
	assert e.doc.text() == "cd\nef";
	assert heads(e) == "1";
	e.select(single(4));
	run(e, "deleteLine");
	assert e.doc.text() == "cd";
	assert heads(e) == "1";
	run(e, "deleteLine");
	assert e.doc.text() == "";
	assert heads(e) == "0";
}

test "a new line below or above keeps the indent" {
	const run = runner();
	const e = editorAt("\tab", [2]);
	run(e, "newlineBelow");
	assert e.doc.text() == "\tab\n\t";
	assert heads(e) == "5";
	e.select(single(1));
	run(e, "newlineAbove");
	assert e.doc.text() == "\t\n\tab\n\t";
	assert heads(e) == "1";
}

test "a cursor added below lands at the same column" {
	const run = runner();
	const e = editorAt("abc\nabc\nab", [2]);
	run(e, "addCursorBelow");
	run(e, "addCursorBelow");
	assert heads(e) == "2,6,10";
	insertText(e, "!");
	assert e.doc.text() == "ab!c\nab!c\nab!";
}

test "a double-click drag selects whole words" {
	const e = editorAt("one two three", [0]);
	const g = press(e, 5, 2, false, false);
	assert heads(e) == "4-7";
	drag(e, g, 10);
	assert heads(e) == "4-13";
	drag(e, g, 1);
	assert heads(e) == "7-0";
}

test "alt-click adds a cursor and shift-click extends the primary" {
	const e = editorAt("abcdef", [1]);
	const _a = press(e, 4, 1, false, true);
	assert heads(e) == "1,4";
	assert e.selections.primary == 1;
	const _b = press(e, 6, 1, true, false);
	assert heads(e) == "1,4-6";
}

test "home and end stop at the wrapped row's ends before the line's" {
	const run = runner();
	const e = editorAt("aaaa bbbb cccc", [7]);
	run(e, "toggleWrap");
	run(e, "end");
	assert heads(e) == "9";
	run(e, "end");
	assert heads(e) == "14";
	run(e, "home");
	assert heads(e) == "10";
	run(e, "home");
	assert heads(e) == "0";
	run(e, "selectEnd");
	assert heads(e) == "0-4";
}

test "home from inside the indent goes to the line start" {
	const run = runner();
	const e = editorAt("\t\tab", [1]);
	run(e, "home");
	assert heads(e) == "0";
	run(e, "home");
	assert heads(e) == "2";
}

test "home, end, word and document motions, and their select forms keep the anchor" {
	const run = runner();
	const e = editorAt("\tfoo bar\nbaz", [5]);
	run(e, "home");
	assert heads(e) == "1";
	run(e, "home");
	assert heads(e) == "0";
	run(e, "end");
	assert heads(e) == "8";
	run(e, "selectHome");
	assert heads(e) == "8-1";
	run(e, "wordRight");
	assert heads(e) == "4";
	run(e, "selectWordLeft");
	assert heads(e) == "4-1";
	run(e, "docEnd");
	assert heads(e) == "12";
	run(e, "selectDocStart");
	assert heads(e) == "12-0";
	run(e, "selectEnd");
	assert heads(e) == "12-8";
	run(e, "selectWordRight");
	assert heads(e) == "12-9";
	run(e, "docStart");
	assert heads(e) == "0";
}

test "page motions move by the context's page rows and keep the goal column" {
	const run = runner();
	const e = editorAt("a\nb\nc\nd", [1]);
	run(e, "pageDown");
	assert heads(e) == "5";
	run(e, "selectPageDown");
	assert heads(e) == "5-7";
	run(e, "pageUp");
	assert heads(e) == "3";
}

test "select line takes whole lines, and select all then collapse ends at the document end" {
	const run = runner();
	const e = editorAt("one\ntwo\nthree", [5]);
	run(e, "selectLine");
	assert heads(e) == "4-8";
	e.select({ ranges: [span(1, 5)], primary: 0 });
	run(e, "selectLine");
	assert heads(e) == "0-8";
	run(e, "selectAll");
	assert heads(e) == "0-13";
	run(e, "collapse");
	assert heads(e) == "13";
}

test "cut without a selection takes the whole line, with one it takes the selection" {
	const run = runner();
	const e = editorAt("one\ntwo\nthree", [5]);
	run(e, "cut");
	assert e.doc.text() == "one\nthree";
	assert heads(e) == "4";
	run(e, "docStart");
	run(e, "paste");
	assert e.doc.text() == "two\none\nthree";
	e.select({ ranges: [span(4, 7)], primary: 0 });
	run(e, "cut");
	assert e.doc.text() == "two\n\nthree";
	assert heads(e) == "4";
	const last = editorAt("a\nb", [3]);
	run(last, "cut");
	assert last.doc.text() == "a\n";
	run(last, "paste");
	assert last.doc.text() == "a\nb\n";
}

test "delete and delete word right remove forward from each cursor, one undo step each" {
	const run = runner();
	const e = editorAt("ab cd\nef", [0, 6]);
	run(e, "delete");
	assert e.doc.text() == "b cd\nf";
	assert heads(e) == "0,5";
	run(e, "deleteWordRight");
	assert e.doc.text() == " cd\n";
	assert heads(e) == "0,4";
	run(e, "undo");
	assert e.doc.text() == "b cd\nf";
	run(e, "undo");
	assert e.doc.text() == "ab cd\nef";
}

test "outdent takes a tab or up to four spaces from each selected line" {
	const run = runner();
	const e = editorAt("      x\n\ty\nz", [0]);
	e.select({ ranges: [span(0, 11)], primary: 0 });
	run(e, "outdent");
	assert e.doc.text() == "  x\ny\nz";
	assert heads(e) == "0-6";
	run(e, "outdent");
	assert e.doc.text() == "x\ny\nz";
	assert heads(e) == "0-4";
}

test "with a space indent, tab fills to the next stop, enter and indent add the unit, outdent takes it" {
	const run = runner();
	const e = editorAt("ab", [1]);
	e.indent = "  ";
	run(e, "tab");
	assert e.doc.text() == "a b" && heads(e) == "2";
	run(e, "tab");
	assert e.doc.text() == "a   b" && heads(e) == "4";
	const block = editorAt("if (x) {}", [8]);
	block.indent = "    ";
	run(block, "newline");
	assert block.doc.text() == "if (x) {\n    \n}" && heads(block) == "13";
	const lines = editorAt("a\n   b", [0]);
	lines.indent = "  ";
	lines.select({ ranges: [span(0, 6)], primary: 0 });
	run(lines, "indent");
	assert lines.doc.text() == "  a\n     b";
	run(lines, "outdent");
	run(lines, "outdent");
	assert lines.doc.text() == "a\n b";
}

test "a triple-click selects the line with its break and a drag extends by lines" {
	const e = editorAt("one\ntwo\nthree", [0]);
	const g = press(e, 5, 3, false, false);
	assert heads(e) == "4-8";
	drag(e, g, 10);
	assert heads(e) == "4-13";
	drag(e, g, 1);
	assert heads(e) == "8-0";
}

test "a cursor added above becomes primary and stops at the first line" {
	const run = runner();
	const e = editorAt("abc\nabc", [6]);
	run(e, "addCursorAbove");
	assert heads(e) == "2,6";
	assert e.selections.primary == 0;
	run(e, "addCursorAbove");
	assert heads(e) == "2,6";
}

test "next occurrence on an empty line leaves the cursor alone" {
	const run = runner();
	const e = editorAt("a\n\nb", [2]);
	run(e, "selectNextOccurrence");
	assert heads(e) == "2";
}

test "backspace between an inserted pair deletes both" {
	const run = runner();
	const e = editorAt("f", [1]);
	insertText(e, "(");
	assert e.doc.text() == "f()";
	run(e, "backspace");
	assert e.doc.text() == "f" && heads(e) == "1";
	const kept = editorAt("()", [1]);
	run(kept, "backspace");
	assert kept.doc.text() == ")";
}

test "indent shifts the line under each cursor once and outdent takes it back" {
	const run = runner();
	const e = editorAt("a\nb\nc", [1, 3]);
	run(e, "indent");
	assert e.doc.text() == "\ta\n\tb\nc";
	assert heads(e) == "2,5";
	run(e, "outdent");
	assert e.doc.text() == "a\nb\nc";
	assert heads(e) == "1,3";
}

test "joining lines drops the next line's indent for one space and leaves the caret at the seam" {
	const run = runner();
	const e = editorAt("let a =\n    1 +\n\t2;", [2]);
	run(e, "joinLines");
	assert e.doc.text() == "let a = 1 +\n\t2;";
	assert heads(e) == "7";
	run(e, "joinLines");
	assert e.doc.text() == "let a = 1 + 2;";
	assert heads(e) == "11";
	run(e, "undo");
	assert e.doc.text() == "let a = 1 +\n\t2;";
	const blank = editorAt("a\n  \nb", [0]);
	run(blank, "joinLines");
	assert blank.doc.text() == "a\nb";
	assert heads(blank) == "1";
	const last = editorAt("ab", [0]);
	run(last, "joinLines");
	assert last.doc.text() == "ab";
	assert heads(last) == "2";
}

test "joining a selection joins its lines, short of a line it only touches" {
	const run = runner();
	const e = editorAt("a\nb\nc\nd", [0]);
	e.select({ ranges: [span(0, 5)], primary: 0 });
	run(e, "joinLines");
	assert e.doc.text() == "a b c\nd";
	assert heads(e) == "3";
	const touching = editorAt("a\nb\nc", [0]);
	touching.select({ ranges: [span(0, 4)], primary: 0 });
	run(touching, "joinLines");
	assert touching.doc.text() == "a b\nc";
}

test "cursors join their own lines in one step, and cursors on neighbouring lines join as one" {
	const run = runner();
	const e = editorAt("a\nb\nc\nd", [0, 4]);
	run(e, "joinLines");
	assert e.doc.text() == "a b\nc d";
	assert heads(e) == "1,5";
	run(e, "undo");
	assert e.doc.text() == "a\nb\nc\nd";
	const near = editorAt("a\nb\nc", [0, 2]);
	run(near, "joinLines");
	assert near.doc.text() == "a b c";
	assert heads(near) == "3";
}

test "joining a comment line takes the next line's marker, other lines keep theirs" {
	const run = runner();
	const e = editorAt("// one\n  // two\nx", [0]);
	e.lineComment = "// ";
	run(e, "joinLines");
	assert e.doc.text() == "// one two\nx";
	const code = editorAt("x();\n// note", [0]);
	code.lineComment = "// ";
	run(code, "joinLines");
	assert code.doc.text() == "x(); // note";
}

test "escape keeps the oldest of several selections with its range, then collapses it" {
	const run = runner();
	const e = editorAt("foo foo foo", [1]);
	run(e, "selectNextOccurrence");
	run(e, "selectNextOccurrence");
	run(e, "selectNextOccurrence");
	assert heads(e) == "0-3,4-7,8-11";
	run(e, "collapse");
	assert heads(e) == "0-3";
	run(e, "collapse");
	assert heads(e) == "3";
	run(e, "collapse");
	assert heads(e) == "3";
	const above = editorAt("abc\nabc", [6]);
	run(above, "addCursorAbove");
	assert heads(above) == "2,6";
	run(above, "collapse");
	assert heads(above) == "6";
}

test "previous occurrence adds matches backwards and stops once they are all selected" {
	const run = runner();
	const e = editorAt("foo bar foo foo", [13]);
	run(e, "selectPreviousOccurrence");
	assert heads(e) == "12-15";
	run(e, "selectPreviousOccurrence");
	assert heads(e) == "8-11,12-15";
	run(e, "selectPreviousOccurrence");
	assert heads(e) == "0-3,8-11,12-15";
	assert e.selections.primary == 0;
	run(e, "selectPreviousOccurrence");
	assert heads(e) == "0-3,8-11,12-15";
}

test "skipping moves the newest selection on to the next occurrence, wrapping, words from a caret" {
	const run = runner();
	const e = editorAt("foo food foo", [1]);
	run(e, "skipToNextOccurrence");
	assert heads(e) == "0-3";
	run(e, "skipToNextOccurrence");
	assert heads(e) == "9-12";
	run(e, "skipToNextOccurrence");
	assert heads(e) == "0-3";
	const two = editorAt("foo bar foo foo", [0]);
	two.select({ ranges: [span(0, 3)], primary: 0 });
	run(two, "selectNextOccurrence");
	assert heads(two) == "0-3,8-11";
	run(two, "skipToNextOccurrence");
	assert heads(two) == "0-3,12-15";
	assert two.selections.primary == 1;
}

test "subword motions stop inside identifiers and subword deletes are one step each" {
	const run = runner();
	const e = editorAt("fooBar_baz", [0]);
	run(e, "subwordRight");
	assert heads(e) == "3";
	run(e, "selectSubwordRight");
	assert heads(e) == "3-6";
	run(e, "subwordLeft");
	assert heads(e) == "3";
	const del = editorAt("fooBar baz", [6]);
	run(del, "deleteSubwordLeft");
	assert del.doc.text() == "foo baz";
	assert heads(del) == "3";
	run(del, "deleteSubwordRight");
	assert del.doc.text() == "foo";
	run(del, "undo");
	assert del.doc.text() == "foo baz";
}

test "scroll commands hand rows to the context and leave the selection alone" {
	const scrolled: int32[] = [];
	const run = runner([], null, scrolled);
	const e = editorAt("a\nb\nc", [2]);
	run(e, "scrollLineDown");
	run(e, "scrollLineUp");
	run(e, "scrollPageDown");
	run(e, "scrollPageUp");
	assert scrolled.length == 4;
	assert scrolled[0] == 1 && scrolled[1] == -1 && scrolled[2] == 2 && scrolled[3] == -2;
	assert heads(e) == "2";
}

test "selection undo goes back through motions and leaves the text as it is" {
	const run = runner();
	const e = editorAt("one two", [0]);
	run(e, "wordRight");
	run(e, "selectWordRight");
	assert heads(e) == "3-7";
	insertText(e, "X");
	assert e.doc.text() == "oneX";
	run(e, "undoSelection");
	assert heads(e) == "3-4";
	run(e, "undoSelection");
	assert heads(e) == "3";
	run(e, "undoSelection");
	assert heads(e) == "0";
	run(e, "redoSelection");
	assert heads(e) == "3";
	assert e.doc.text() == "oneX";
}

test "a case command converts the word around a caret and selects it, or the selection itself" {
	const run = runner();
	const e = editorAt("foo barBaz qux", [7]);
	run(e, "convertToSnakeCase");
	assert e.doc.text() == "foo bar_baz qux";
	assert heads(e) == "4-11";
	e.select({ ranges: [span(3, 0)], primary: 0 });
	run(e, "convertToUpperCase");
	assert e.doc.text() == "FOO bar_baz qux";
	assert heads(e) == "3-0";
	run(e, "undo");
	assert e.doc.text() == "foo bar_baz qux";
	const end = editorAt("abc def", [3]);
	run(end, "convertToUpperCase");
	assert end.doc.text() == "ABC def";
	assert heads(end) == "0-3";
}

test "a case command that changes nothing leaves the carets where they are" {
	const run = runner();
	const e = editorAt("ABC  x", [1, 4]);
	run(e, "convertToUpperCase");
	assert heads(e) == "1,4";
	run(e, "convertToLowerCase");
	assert e.doc.text() == "abc  x";
	assert heads(e) == "0-3,4";
}

test "case commands run at every cursor as one step, and two carets in one word convert it once" {
	const run = runner();
	const e = editorAt("one two", [1, 5]);
	run(e, "convertToTitleCase");
	assert e.doc.text() == "One Two";
	assert heads(e) == "0-3,4-7";
	run(e, "undo");
	assert e.doc.text() == "one two";
	const word = editorAt("hello", [1, 3]);
	run(word, "convertToUpperCase");
	assert word.doc.text() == "HELLO";
	assert heads(word) == "0-5";
}

test "camel, kebab, opposite and toggled case follow one another on a selection" {
	const run = runner();
	const e = editorAt("foo_bar", [2]);
	run(e, "convertToLowerCamelCase");
	assert e.doc.text() == "fooBar";
	run(e, "convertToUpperCamelCase");
	assert e.doc.text() == "FooBar";
	run(e, "convertToKebabCase");
	assert e.doc.text() == "foo-bar";
	assert heads(e) == "0-7";
	run(e, "convertToOppositeCase");
	assert e.doc.text() == "FOO-BAR";
	run(e, "toggleCase");
	assert e.doc.text() == "foo-bar";
	run(e, "toggleCase");
	assert e.doc.text() == "FOO-BAR";
}

test "sorting takes the whole lines a selection touches and selects them" {
	const run = runner();
	const e = editorAt("c\nb\na\nz", [0]);
	e.select({ ranges: [span(1, 5)], primary: 0 });
	run(e, "sortLinesCaseSensitive");
	assert e.doc.text() == "a\nb\nc\nz";
	assert heads(e) == "0-5";
	run(e, "undo");
	assert e.doc.text() == "c\nb\na\nz";
	const one = editorAt("b\na", [1]);
	run(one, "sortLinesCaseSensitive");
	assert one.doc.text() == "b\na";
	assert heads(one) == "0-1";
	const back = editorAt("b\na", [0]);
	back.select({ ranges: [span(3, 0)], primary: 0 });
	run(back, "sortLinesCaseSensitive");
	assert back.doc.text() == "a\nb";
	assert heads(back) == "3-0";
}

test "line commands work on each block of lines, and neighbouring cursors form one block" {
	const run = runner();
	const e = editorAt("1\n2\n3\nx\n4\n5", [0]);
	e.select({ ranges: [span(0, 3), span(8, 11)], primary: 1 });
	run(e, "reverseLines");
	assert e.doc.text() == "2\n1\n3\nx\n5\n4";
	assert heads(e) == "0-3,8-11";
	assert e.selections.primary == 1;
	const near = editorAt("b\na\nc", [0, 2]);
	run(near, "sortLinesCaseSensitive");
	assert near.doc.text() == "a\nb\nc";
	assert heads(near) == "0-3";
}

test "unique lines drop later repeats, a selection ending at a line start leaves that line out" {
	const run = runner();
	const e = editorAt("a\na\nb\nc\nc", [0]);
	e.select({ ranges: [span(0, 5), span(8, 8)], primary: 0 });
	run(e, "uniqueLinesCaseSensitive");
	assert e.doc.text() == "a\nb\nc\nc";
	assert heads(e) == "0-3,6-7";
	const edge = editorAt("a\na\na", [0]);
	edge.select({ ranges: [span(0, 4)], primary: 0 });
	run(edge, "uniqueLinesCaseSensitive");
	assert edge.doc.text() == "a\na";
	assert heads(edge) == "0-1";
}

test "the case-insensitive line commands fold ASCII case and keep the first of equal lines" {
	const run = runner();
	const e = editorAt("b\nB\na\nA", [0]);
	run(e, "selectAll");
	run(e, "sortLinesCaseInsensitive");
	assert e.doc.text() == "a\nA\nb\nB";
	run(e, "uniqueLinesCaseInsensitive");
	assert e.doc.text() == "a\nb";
	assert heads(e) == "0-3";
}

test "a block comment wraps a selection, selected with its markers, and comes back off" {
	const run = runner();
	const e = editorAt("let x = 1 + 2;", [0]);
	e.blockComment = { open: "/* ", close: " */" };
	e.select({ ranges: [span(8, 9)], primary: 0 });
	run(e, "toggleBlockComments");
	assert e.doc.text() == "let x = /* 1 */ + 2;";
	assert heads(e) == "8-15";
	run(e, "toggleBlockComments");
	assert e.doc.text() == "let x = 1 + 2;";
	assert heads(e) == "8-9";
	e.blockComment = null;
	run(e, "toggleBlockComments");
	assert e.doc.text() == "let x = 1 + 2;";
}

test "a caret inside a block comment takes it off, a caret outside one wraps an empty comment" {
	const run = runner();
	const e = editorAt("let x = /* 1 */ + 2;", [12]);
	e.blockComment = { open: "/* ", close: " */" };
	run(e, "toggleBlockComments");
	assert e.doc.text() == "let x = 1 + 2;";
	assert heads(e) == "9";
	const empty = editorAt("ab", [1]);
	empty.blockComment = { open: "/* ", close: " */" };
	run(empty, "toggleBlockComments");
	assert empty.doc.text() == "a/*  */b";
	assert heads(empty) == "1-7";
	run(empty, "toggleBlockComments");
	assert empty.doc.text() == "ab";
	assert heads(empty) == "1";
}

test "block comments span lines, wrap each selection, and one comment comes off once" {
	const run = runner();
	const e = editorAt("f {\n\tx;\n}", [0]);
	e.blockComment = { open: "/* ", close: " */" };
	e.select({ ranges: [span(0, 4)], primary: 0 });
	run(e, "toggleBlockComments");
	assert e.doc.text() == "/* f {\n */\tx;\n}";
	assert heads(e) == "0-10";
	run(e, "toggleBlockComments");
	assert e.doc.text() == "f {\n\tx;\n}";
	assert heads(e) == "0-4";
	const two = editorAt("a b", [0]);
	two.blockComment = { open: "/* ", close: " */" };
	two.select({ ranges: [span(0, 1), span(2, 3)], primary: 0 });
	run(two, "toggleBlockComments");
	assert two.doc.text() == "/* a */ /* b */";
	assert heads(two) == "0-7,8-15";
	const inside = editorAt("/* ab */", [4, 5]);
	inside.blockComment = { open: "/* ", close: " */" };
	run(inside, "toggleBlockComments");
	assert inside.doc.text() == "ab";
	assert heads(inside) == "1,2";
}

test "a selection holding a block comment with only blanks around it takes the comment off" {
	const run = runner();
	const e = editorAt(" /* a */ ", [0]);
	e.blockComment = { open: "/* ", close: " */" };
	e.select({ ranges: [span(0, 9)], primary: 0 });
	run(e, "toggleBlockComments");
	assert e.doc.text() == " a ";
}

test "up and down step over a folded block, and left and right jump across its placeholder" {
	const run = runner();
	const text = "a {\n  b\n  c\n}\nd";
	const e = editorAt(text, [0]);
	run(e, "fold");
	assert heads(e) == "0";
	run(e, "down");
	assert heads(e) == "14";
	run(e, "up");
	assert heads(e) == "0";
	run(e, "end");
	assert heads(e) == "13";
	run(e, "left");
	assert heads(e) == "12";
	run(e, "left");
	assert heads(e) == "3";
	run(e, "right");
	assert heads(e) == "12";
	run(e, "home");
	assert heads(e) == "0";
}

test "backspace after a folded block deletes what it hides, and unfolding brings the lines back" {
	const run = runner();
	const e = editorAt("a {\n  b\n}\nc", [0]);
	run(e, "toggleFold");
	run(e, "down");
	run(e, "up");
	run(e, "end");
	run(e, "left");
	run(e, "backspace");
	assert e.doc.text() == "a {}\nc" && heads(e) == "3";
	run(e, "undo");
	run(e, "unfoldAll");
	run(e, "foldAtLevel1");
	run(e, "unfoldLines");
	run(e, "foldRecursive");
	run(e, "unfoldRecursive");
	assert heads(e) == "8";
	run(e, "foldAll");
	run(e, "down");
	assert heads(e) == "11";
}
