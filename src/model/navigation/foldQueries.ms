import { Document } from "../core/document";

export const PLACEHOLDER = "⋯";

export struct Fold {
	from: int32;
	to: int32;
}

function firstEndingAfter(folds: Fold[], offset: int32): int32 {
	let low = 0;
	let high = folds.length as int32;
	while (low < high) {
		const middle = (low + high) >> 1;
		if (folds[middle].to > offset) { high = middle; } else { low = middle + 1; }
	}
	return low;
}

export function foldHolding(folds: Fold[], offset: int32): Fold | null {
	const k = firstEndingAfter(folds, offset);
	return k < (folds.length as int32) && folds[k].from < offset ? folds[k] : null;
}

export function foldsWithin(folds: Fold[], from: int32, to: int32): Fold[] {
	const out: Fold[] = [];
	for (let k = firstEndingAfter(folds, from); k < (folds.length as int32) && folds[k].from < to; k++) {
		out.push(folds[k]);
	}
	return out;
}

export function lineHidden(this doc: Document, folds: Fold[], line: int32): boolean {
	if (folds.length == 0) { return false; }
	const start = doc.lineStart(line);
	const k = firstEndingAfter(folds, start - 1);
	return k < (folds.length as int32) && folds[k].from < start;
}

export function shownLine(this doc: Document, folds: Fold[], line: int32): int32 {
	let at = line;
	while (doc.lineHidden(folds, at)) {
		at = doc.lineOf(folds[firstEndingAfter(folds, doc.lineStart(at) - 1)].from);
	}
	return at;
}

export function shownEnd(this doc: Document, folds: Fold[], line: int32): int32 {
	let end = doc.lineEnd(line);
	for (let k = firstEndingAfter(folds, doc.lineStart(line)); k < (folds.length as int32) && folds[k].from <= end; k++) {
		end = doc.lineEnd(doc.lineOf(folds[k].to));
	}
	return end;
}

export function lineAfter(this doc: Document, folds: Fold[], line: int32): int32 {
	if (folds.length == 0) { return line + 1; }
	return doc.lineOf(doc.shownEnd(folds, doc.shownLine(folds, line))) + 1;
}

export function lineFolded(this doc: Document, folds: Fold[], line: int32): boolean {
	if (folds.length == 0) { return false; }
	const k = firstEndingAfter(folds, doc.lineStart(line));
	return k < (folds.length as int32) && folds[k].from <= doc.lineEnd(line);
}

test "fold queries see the lines a fold hides, the display line holding them, and where it ends" {
	const doc = new Document("a {\n  b\n  c\n}\nd");
	const folds: Fold[] = [{ from: 3, to: 12 }];
	assert foldHolding(folds, 5) !== null && foldHolding(folds, 3) === null && foldHolding(folds, 12) === null;
	assert foldsWithin(folds, 0, 3).length == 0 && foldsWithin(folds, 0, 4).length == 1;
	assert !doc.lineHidden(folds, 0) && doc.lineHidden(folds, 1) && doc.lineHidden(folds, 3) && !doc.lineHidden(folds, 4);
	assert doc.shownLine(folds, 2) == 0 && doc.shownLine(folds, 4) == 4;
	assert doc.shownEnd(folds, 0) == 13 && doc.lineAfter(folds, 0) == 4;
	assert doc.lineFolded(folds, 0) && !doc.lineFolded(folds, 3) && !doc.lineFolded(folds, 4);
}

test "with no folds every line shows as itself" {
	const doc = new Document("a\nb");
	assert !doc.lineHidden([], 1) && doc.shownLine([], 1) == 1 && doc.lineAfter([], 0) == 1 && doc.shownEnd([], 0) == 1;
}
