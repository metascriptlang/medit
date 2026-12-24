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

when (testBuild) {
	test "with no editorconfig an editor takes its indent from the text and its markers and save rules from the path" {
		const e = editorFor("notes.md", "a\n\tb\n");
		assert e.indent == "\t" && e.lineComment === null && !e.trimOnSave && e.finalNewlineOnSave;
		assert editorFor("y.ms", "f {\n  g\n}\n").indent == "  " && editorFor("y.ms", "").lineComment == "// ";
	}
}
