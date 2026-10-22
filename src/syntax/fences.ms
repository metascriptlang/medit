import { Document } from "../model/core/document";
import { Tone } from "../view/tone";
import { Syntax, covers } from "./syntax";

const METASCRIPT = "metascript";

// Tones for the code fences of hover and signature cards in a language the syntax covers, else
// none; one parser serves every fence and starts on the first one.
export function fenceHighlighter(): (source: string, language: string) => Tone[] | null {
	let doc: Document | null = null;
	let syntax: Syntax | null = null;
	return (source: string, language: string): Tone[] | null => {
		if (language != METASCRIPT && !covers(`.${language}`)) { return null; }
		if (syntax === null) {
			doc = new Document("");
			syntax = new Syntax();
		}
		const d = doc as Document;
		const _old = d.splice({ from: 0, to: d.length(), text: source });
		return (syntax as Syntax).tonesIn(d, 0, d.length());
	};
}

when (testBuild) {
	test "a fence in a covered language gets tones, another language none" {
		const highlight = fenceHighlighter();
		assert highlight("x = 1", "python") === null;
		const tones = highlight("let x = 1;", METASCRIPT) as Tone[];
		assert tones.length == 10 && tones[0] == Tone.Keyword;
		const again = highlight("const", "ms") as Tone[];
		assert again.length == 5 && again[0] == Tone.Keyword;
	}
}
