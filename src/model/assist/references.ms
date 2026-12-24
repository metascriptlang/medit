import { Anchor, Bias } from "../core/document";
import { Editor, Placed } from "../core/editor";
import { MenuMove, moved } from "../lists/menu";
import { end, primaryRange, single, start } from "../core/selection";

export struct Place {
	uri: string;
	line: int32;
	character: int32;
	here: [int32, int32] | null;
}

export enum Seek {
	References,
	Definitions,
	TypeDefinitions,
	Implementations,
	Declarations,
}

export function nounOf(seek: Seek): string {
	return match (seek) {
		Seek.References => "references",
		Seek.Definitions => "definitions",
		Seek.TypeDefinitions => "type definitions",
		Seek.Implementations => "implementations",
		Seek.Declarations => "declarations",
	};
}

export interface ReferenceProvider {
	ask: (seek: Seek, offset: int32, done: (found: Place[] | null) => void) => int32;
	cancel: (id: int32) => void;
	refusal: (seek: Seek) => string;
}

struct Held {
	place: Place;
	from: Anchor | null;
	to: Anchor | null;
}

function before(a: Place, b: Place): number {
	const aHere = a.here !== null;
	const bHere = b.here !== null;
	if (aHere != bHere) { return aHere ? -1 : 1; }
	if (aHere) {
		const [af, at] = a.here as [int32, int32];
		const [bf, bt] = b.here as [int32, int32];
		return af != bf ? af - bf : bt - at;
	}
	if (a.uri != b.uri) { return a.uri < b.uri ? -1 : 1; }
	return a.line != b.line ? a.line - b.line : a.character - b.character;
}

function same(a: Place, b: Place): boolean {
	if (a.here !== null && b.here !== null) {
		const [af, at] = a.here as [int32, int32];
		const [bf, bt] = b.here as [int32, int32];
		return af == bf && at == bt;
	}
	return a.here === null && b.here === null && a.uri == b.uri && a.line == b.line && a.character == b.character;
}

// The places that refer to the symbol under the primary cursor, or that define, type, implement
// or declare it, this document's first in document order. With one place besides the cursor's
// own the cursor goes there; with more they are listed, and moving through the list puts the
// cursor on each, until the list is confirmed or dismissed, which puts it back.
export class References {
	selected: int32 = 0;
	private editor: Editor;
	private provider: ReferenceProvider;
	private told: (message: string) => void;
	private changed: () => void;
	private away: (p: Place) => string | null;
	private jump: (from: int32, to: int32) => void;
	private held: Held[] = [];
	private origin: Placed | null = null;
	private asked: int32 = -1;
	private seq: int32 = 0;

	constructor(
		editor: Editor,
		provider: ReferenceProvider,
		told: (message: string) => void,
		changed: () => void,
		away: (p: Place) => string | null,
		jump: (from: int32, to: int32) => void,
	) {
		this.editor = editor;
		this.provider = provider;
		this.told = told;
		this.changed = changed;
		this.away = away;
		this.jump = jump;
	}

	private go(p: Place): void {
		const failed = this.away(p);
		if (failed !== null) { this.told(failed as string); }
	}

	find(seek: Seek = Seek.References): void {
		this.dismiss();
		if (this.asked >= 0) { this.provider.cancel(this.asked); }
		this.seq += 1;
		const seq = this.seq;
		const noun = nounOf(seek);
		const r = this.editor.selections.primaryRange();
		const id = this.provider.ask(seek, r.head, (found: Place[] | null): void => {
			if (seq != this.seq) { return; }
			this.asked = -1;
			if (found === null) {
				this.told(`finding ${noun} failed`);
				return;
			}
			this.show(found as Place[], noun);
		});
		if (id < 0) { this.told(this.provider.refusal(seek)); }
		else { this.asked = id; }
	}

	shown(): boolean { return this.held.length > 0; }

	// The listed places, offsets as the document is now.
	places(): Place[] {
		const doc = this.editor.doc;
		return this.held.map((h: Held): Place => {
			if (h.from === null) { return h.place; }
			const from = doc.resolve(h.from as Anchor);
			return { ...h.place, here: [from, Math.max(from, doc.resolve(h.to as Anchor))] };
		});
	}

	move(m: MenuMove): void {
		const n = this.held.length as int32;
		if (n == 0) { return; }
		this.selected = moved(this.selected, n, m);
		this.preview();
		this.changed();
	}

	confirm(): void {
		if (!this.shown()) { return; }
		const p = this.places()[this.selected];
		this.close();
		if (p.here === null) { this.go(p); }
	}

	dismiss(): void {
		if (!this.shown()) { return; }
		if (this.origin !== null) { this.editor.returnTo(this.origin as Placed); }
		this.close();
	}

	private show(found: Place[], noun: string): void {
		const sorted = found.slice(0);
		sorted.sort(before);
		const list: Place[] = [];
		for (const p of sorted) {
			if (list.length == 0 || !same(list[list.length - 1], p)) { list.push(p); }
		}
		const r = this.editor.selections.primaryRange();
		const from = r.start();
		const to = r.end();
		const covers = (p: Place): boolean => p.here !== null && (p.here as [int32, int32])[0] <= from && to <= (p.here as [int32, int32])[1];
		const others = list.filter((p: Place): boolean => !covers(p));
		if (others.length == 0) {
			this.told(list.length == 0 ? `no ${noun} found` : `no other ${noun} found`);
			return;
		}
		if (others.length == 1) {
			const p = others[0];
			if (p.here === null) { this.go(p); }
			else { this.jump((p.here as [int32, int32])[0], (p.here as [int32, int32])[1]); }
			this.changed();
			return;
		}
		const doc = this.editor.doc;
		this.held = list.map((p: Place): Held => p.here === null ? { place: p, from: null, to: null } : {
			place: p,
			from: doc.anchor((p.here as [int32, int32])[0], Bias.Left),
			to: doc.anchor((p.here as [int32, int32])[1], Bias.Right),
		});
		this.origin = this.editor.placed();
		this.selected = 0;
		for (let i = (list.length as int32) - 1; i >= 0; i--) {
			if (covers(list[i])) { this.selected = i; }
		}
		this.changed();
	}

	private preview(): void {
		const p = this.places()[this.selected];
		if (p.here !== null) { this.editor.select(single((p.here as [int32, int32])[0])); }
	}

	close(): void {
		if (!this.shown()) { return; }
		this.empty();
		this.changed();
	}

	dispose(): void {
		if (this.asked >= 0) { this.provider.cancel(this.asked); }
		this.seq += 1;
		this.empty();
	}

	private empty(): void {
		const doc = this.editor.doc;
		for (const h of this.held) {
			if (h.from !== null) {
				doc.release(h.from as Anchor);
				doc.release(h.to as Anchor);
			}
		}
		this.held = [];
		this.selected = 0;
		this.origin = null;
	}
}

when (testBuild) {
	import { Document } from "../core/document";
	import { reloaded } from "../editing/reload";

	class Fake {
		asks: int32[] = [];
		sought: Seek[] = [];
		answers: Array<(found: Place[] | null) => void> = [];
		cancelled: int32[] = [];
		refuses: boolean = false;

		provider(): ReferenceProvider {
			return {
				ask: (seek: Seek, offset: int32, done: (found: Place[] | null) => void): int32 => {
					if (this.refuses) { return -1; }
					this.asks.push(offset);
					this.sought.push(seek);
					this.answers.push(done);
					return this.answers.length as int32;
				},
				cancel: (id: int32): void => { this.cancelled.push(id); },
				refusal: (seek: Seek): string => `the server finds no ${nounOf(seek)}`,
			};
		}
	}

	function finding(text: string): [Editor, Fake, References, string[]] {
		const e = new Editor(new Document(text));
		const fake = new Fake();
		const notes: string[] = [];
		const away = (p: Place): string | null => `${p.uri}:${p.line + 1}:${p.character + 1} is not open`;
		const jump = (from: int32, to: int32): void => { e.select(single(from)); };
		return [e, fake, new References(e, fake.provider(), (m: string): void => { notes.push(m); }, (): void => {}, away, jump), notes];
	}

	function at(from: int32, to: int32): Place {
		return { uri: "file:///a.ms", line: 0, character: from, here: [from, to] };
	}

	test "references are listed in document order with others after, and moving previews each" {
		const [e, fake, refs, notes] = finding("ab + ab + ab");
		e.select(single(6));
		refs.find();
		assert fake.asks[0] == 6;
		const other: Place = { uri: "file:///b.ms", line: 3, character: 2, here: null };
		fake.answers[0]([other, at(10, 12), at(5, 7), at(0, 2), at(5, 7)]);
		assert refs.shown() && refs.places().length == 4 && refs.places()[3].here === null;
		assert refs.selected == 1;
		refs.move(MenuMove.Next);
		assert e.selections.primaryRange().head == 10;
		refs.move(MenuMove.Last);
		assert refs.selected == 3 && e.selections.primaryRange().head == 10;
		refs.confirm();
		assert !refs.shown() && notes[0] == "file:///b.ms:4:3 is not open";
		refs.find();
		fake.answers[1]([at(0, 2), at(5, 7), at(10, 12)]);
		refs.move(MenuMove.Previous);
		assert refs.selected == 1 && e.selections.primaryRange().head == 5;
		refs.dismiss();
		assert e.selections.primaryRange().head == 10 && !refs.shown();
	}

	test "one other reference is jumped to, none is told, and a failure is told" {
		const [e, fake, refs, notes] = finding("ab + ab");
		e.select(single(1));
		refs.find();
		fake.answers[0]([at(0, 2), at(5, 7)]);
		assert !refs.shown() && e.selections.primaryRange().head == 5;
		refs.find();
		fake.answers[1]([at(5, 7)]);
		assert notes[0] == "no other references found";
		refs.find();
		fake.answers[2](null);
		assert notes[1] == "finding references failed";
	}

	test "a definition, type, implementation or declaration is sought the same way and named in what is told" {
		const [e, fake, refs, notes] = finding("ab + ab");
		e.select(single(6));
		refs.find(Seek.Implementations);
		assert fake.sought[0] == Seek.Implementations;
		fake.answers[0]([at(0, 2)]);
		assert !refs.shown() && e.selections.primaryRange().head == 0;
		refs.find(Seek.TypeDefinitions);
		fake.answers[1]([]);
		assert notes[0] == "no type definitions found";
		e.select(single(6));
		refs.find(Seek.Declarations);
		fake.answers[2]([at(0, 2), { uri: "file:///b.h", line: 1, character: 0, here: null }]);
		assert refs.shown() && refs.places().length == 2 && refs.selected == 0;
		refs.dismiss();
		refs.find(Seek.Definitions);
		fake.answers[3](null);
		assert notes[1] == "finding definitions failed";
		fake.refuses = true;
		refs.find(Seek.Implementations);
		assert notes[2] == "the server finds no implementations";
	}

	test "dismissing the list after the file changed puts the cursor back on its text, or keeps it inside a shorter file" {
		const [e, fake, refs, _n] = finding("ab + ab + ab");
		e.select(single(11));
		refs.find();
		fake.answers[0]([at(0, 2), at(5, 7), at(10, 12)]);
		refs.move(MenuMove.First);
		new Editor(e.doc).replaceSelections("1 + ");
		refs.dismiss();
		assert e.selections.primaryRange().head == 15;
		refs.find();
		fake.answers[1]([at(4, 6), at(9, 11), at(14, 16)]);
		refs.move(MenuMove.First);
		reloaded(e, "ab");
		refs.dismiss();
		assert !refs.shown() && e.selections.primaryRange().head <= 2;
	}
}
