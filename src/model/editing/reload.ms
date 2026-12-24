import { Editor } from "../core/editor";
import { Document } from "../core/document";
import { acceptLater } from "../core/lateEdits";
import { refined } from "./patch";
import { single } from "../core/selection";

export enum OnDisk { Same, Reload, Conflict, Deleted }

export function onDisk(was: string, now: string, dirty: boolean): OnDisk {
	if (now == was) { return OnDisk.Same; }
	if (now.byteLength == 0) { return OnDisk.Deleted; }
	return dirty ? OnDisk.Conflict : OnDisk.Reload;
}

export function reloaded(e: Editor, fileText: string): void {
	const doc = e.doc;
	const body = doc.adoptFile(fileText);
	if (body != doc.text()) {
		const _skipped = acceptLater(e, refined(doc, [{ from: 0, to: doc.length(), text: body }]), doc.version(), "");
	}
	e.markSaved();
}

test "a stamp that moved reloads a clean file, and marks a dirty one in conflict" {
	assert onDisk("a", "a", true) == OnDisk.Same && onDisk("", "", false) == OnDisk.Same;
	assert onDisk("a", "b", false) == OnDisk.Reload && onDisk("a", "b", true) == OnDisk.Conflict;
	assert onDisk("a", "", false) == OnDisk.Deleted && onDisk("a", "", true) == OnDisk.Deleted;
	assert onDisk("", "b", true) == OnDisk.Conflict;
}

test "a reload changes only what differs, keeps the caret, is clean and undoes in one step" {
	const e = new Editor(new Document("one\ntwo\nthree\n"));
	e.select(single(10));
	reloaded(e, "zero\none\ntwo\nthree\n");
	assert e.doc.text() == "zero\none\ntwo\nthree\n" && e.selections.primaryRange().head == 15;
	assert !e.isDirty();
	e.undo();
	assert e.doc.text() == "one\ntwo\nthree\n" && e.isDirty();
}

test "a reload takes the file's line breaks and byte order mark" {
	const e = new Editor(new Document("a\nb\n"));
	reloaded(e, "﻿a\r\nb\r\nc\r\n");
	assert e.doc.text() == "a\nb\nc\n" && e.doc.fileText() == "﻿a\r\nb\r\nc\r\n" && !e.isDirty();
	const same = new Editor(new Document("x\n"));
	reloaded(same, "x\r\n");
	assert !same.canUndo() && same.doc.fileText() == "x\r\n";
}

test "a deleted file stays unsaved until it is saved again" {
	const e = new Editor(new Document("kept"));
	e.markUnsaved();
	assert e.isDirty();
	e.markSaved();
	assert !e.isDirty();
}

test "a reload told to one editor moves another's caret with its text, and undone there brings the old text back unsaved" {
	const file = new Editor(new Document("one\ntwo\nthree\n"));
	const pane = new Editor(file.doc);
	pane.select(single(10));
	reloaded(file, "zero\none\ntwo\nthree\n");
	assert pane.selections.primaryRange().head == 15 && !pane.isDirty();
	assert pane.undo() && file.doc.text() == "one\ntwo\nthree\n";
	assert pane.selections.primaryRange().head == 10 && file.isDirty() && pane.isDirty();
	assert pane.redo() && !file.isDirty();
}
