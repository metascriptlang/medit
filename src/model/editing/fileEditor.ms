import { Document } from "../core/document";
import { Editor } from "../core/editor";
import { blockCommentOf, docCommentOf, endsWithNewlineOnSave, lineCommentOf, trimsOnSave } from "../core/language";
import { EditorConfigFile, editorConfigFor, indentFor } from "./editorconfig";
import { guessIndent } from "./indent";

// An editor over a file's text, with the comment markers of its type, its indent and its save rules.
export function editorFor(path: string, text: string, configs: EditorConfigFile[] = []): Editor {
	const editor = new Editor(new Document(text));
	editor.lineComment = lineCommentOf(path);
	editor.blockComment = blockCommentOf(path);
	editor.docComment = docCommentOf(path);
	const settings = editorConfigFor(configs, path);
	editor.indent = indentFor(settings, guessIndent(editor.doc));
	editor.trimOnSave = settings.trimTrailingWhitespace ?? trimsOnSave(path);
	editor.finalNewlineOnSave = settings.insertFinalNewline ?? endsWithNewlineOnSave(path);
	return editor;
}

export function editorBeside(e: Editor): Editor {
	const beside = new Editor(e.doc);
	beside.lineComment = e.lineComment;
	beside.blockComment = e.blockComment;
	beside.docComment = e.docComment;
	beside.indent = e.indent;
	beside.trimOnSave = e.trimOnSave;
	beside.finalNewlineOnSave = e.finalNewlineOnSave;
	return beside;
}

when (testBuild) {
	test "with no editorconfig an editor takes its indent from the text and its markers and save rules from the path" {
		const e = editorFor("notes.md", "a\n\tb\n");
		assert e.indent == "\t" && e.lineComment === null && !e.trimOnSave && e.finalNewlineOnSave;
		assert editorFor("y.ms", "f {\n  g\n}\n").indent == "  " && editorFor("y.ms", "").lineComment == "// ";
	}

	test "an editor beside another has the file's text, history, markers, indent and save rules, and its own cursor" {
		const file = editorFor("a.ms", "f {\n  g\n}\n");
		file.trimOnSave = false;
		file.finalNewlineOnSave = false;
		file.replaceSelections("x");
		const beside = editorBeside(file);
		assert beside.doc === file.doc && beside.isDirty() && beside.selections.ranges[0].head == 0;
		assert beside.lineComment == "// " && beside.blockComment !== null && beside.indent == "  ";
		assert (beside.docComment === null) == (file.docComment === null);
		assert !beside.trimOnSave && !beside.finalNewlineOnSave;
		assert beside.undo() && file.doc.text() == "f {\n  g\n}\n" && !file.isDirty();
	}
}
