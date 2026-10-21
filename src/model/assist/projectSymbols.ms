import { MenuMove } from "./completer";
import { FuzzyMatch, fuzzyMatch } from "../../text/fuzzy";

export const PROJECT_SYMBOL_ROWS: int32 = 100;
const QUALIFIER = "::";

export struct ProjectSymbol {
	name: string;
	kind: int32;
	container: string;
	uri: string;
	line: int32;
	character: int32;
}

export interface ProjectSymbolProvider {
	ask: (query: string, done: (found: ProjectSymbol[] | null) => void) => int32;
	cancel: (id: int32) => void;
	refusal: () => string;
}

export struct SymbolRow {
	index: int32;
	positions: int32[];
	score: float64;
	inside: boolean;
}

const KIND_NAMES = [
	"file", "module", "namespace", "package", "class", "method", "property", "field", "constructor", "enum",
	"interface", "function", "variable", "constant", "string", "number", "boolean", "array", "object", "key",
	"null", "enum member", "struct", "event", "operator", "type parameter",
];

export function kindName(kind: int32): string {
	return kind >= 1 && kind <= (KIND_NAMES.length as int32) ? KIND_NAMES[kind - 1] : "symbol";
}

function nameQuery(query: string): string {
	const cut = query.lastIndexOf(QUALIFIER);
	return (cut < 0 ? query : query.slice(cut + QUALIFIER.length, query.length)).trim();
}

// The symbols of the whole project that the language server of the active file finds for the
// query, asked again on each change of it. What is already listed is filtered at once, and the
// server's answer replaces it when it comes; symbols in the project's files rank above the rest.
export class ProjectSymbols {
	selected: int32 = 0;
	private provider: ProjectSymbolProvider | null = null;
	private inside: (uri: string) => boolean;
	private told: (message: string) => void;
	private changed: () => void;
	private symbols: ProjectSymbol[] = [];
	private listed: SymbolRow[] = [];
	private showing: boolean = false;
	private typed: string = "";
	private asked: int32 = -1;
	private seq: int32 = 0;

	constructor(inside: (uri: string) => boolean, told: (message: string) => void, changed: () => void) {
		this.inside = inside;
		this.told = told;
		this.changed = changed;
	}

	open(provider: ProjectSymbolProvider): void {
		this.close();
		this.provider = provider;
		this.symbols = [];
		this.typed = "";
		if (!this.ask()) { return; }
		this.showing = true;
		this.filter();
		this.changed();
	}

	shown(): boolean { return this.showing; }

	rows(): SymbolRow[] { return this.listed; }

	symbol(index: int32): ProjectSymbol { return this.symbols[index]; }

	query(text: string): void {
		if (!this.showing) { return; }
		this.typed = text;
		this.filter();
		this.changed();
		if (!this.ask()) { this.close(); }
	}

	move(m: MenuMove): void {
		const n = this.listed.length as int32;
		if (n == 0) { return; }
		this.selected = match (m) {
			MenuMove.Previous => this.selected > 0 ? this.selected - 1 : n - 1,
			MenuMove.Next => this.selected + 1 < n ? this.selected + 1 : 0,
			MenuMove.First => 0,
			MenuMove.Last => n - 1,
		};
		this.changed();
	}

	confirm(): ProjectSymbol | null {
		if (!this.showing) { return null; }
		const picked = this.selected < (this.listed.length as int32) ? this.symbols[this.listed[this.selected].index] : null;
		this.close();
		return picked;
	}

	close(): void {
		if (this.asked >= 0 && this.provider !== null) { (this.provider as ProjectSymbolProvider).cancel(this.asked); }
		this.asked = -1;
		this.seq += 1;
		if (!this.showing) { return; }
		this.showing = false;
		this.listed = [];
		this.selected = 0;
		this.changed();
	}

	private ask(): boolean {
		const provider = this.provider as ProjectSymbolProvider;
		if (this.asked >= 0) { provider.cancel(this.asked); }
		this.seq += 1;
		const seq = this.seq;
		const id = provider.ask(this.typed, (found: ProjectSymbol[] | null): void => {
			if (seq != this.seq) { return; }
			this.asked = -1;
			if (found === null) {
				this.told("finding symbols in the project failed");
				return;
			}
			this.symbols = found as ProjectSymbol[];
			this.filter();
			this.changed();
		});
		if (id < 0) {
			this.asked = -1;
			this.told(provider.refusal());
			return false;
		}
		this.asked = id;
		return true;
	}

	private filter(): void {
		const wanted = nameQuery(this.typed);
		const found: SymbolRow[] = [];
		for (let i = 0; i < (this.symbols.length as int32); i++) {
			const m = fuzzyMatch(wanted, this.symbols[i].name, false);
			if (m === null) { continue; }
			const hit = m as FuzzyMatch;
			found.push({ index: i, positions: hit.positions, score: hit.score, inside: this.inside(this.symbols[i].uri) });
		}
		found.sort((a: SymbolRow, b: SymbolRow): number => {
			if (a.inside != b.inside) { return a.inside ? -1 : 1; }
			if (a.score != b.score) { return a.score > b.score ? -1 : 1; }
			const nameA = this.symbols[a.index].name;
			const nameB = this.symbols[b.index].name;
			return nameA < nameB ? -1 : nameA > nameB ? 1 : a.index - b.index;
		});
		this.listed = found.length > PROJECT_SYMBOL_ROWS ? found.slice(0, PROJECT_SYMBOL_ROWS) : found;
		this.selected = 0;
	}
}

when (testBuild) {
	class Fake {
		queries: string[] = [];
		answers: Array<(found: ProjectSymbol[] | null) => void> = [];
		cancelled: int32[] = [];
		refuses: boolean = false;

		provider(): ProjectSymbolProvider {
			return {
				ask: (query: string, done: (found: ProjectSymbol[] | null) => void): int32 => {
					if (this.refuses) { return -1; }
					this.queries.push(query);
					this.answers.push(done);
					return this.answers.length as int32;
				},
				cancel: (id: int32): void => { this.cancelled.push(id); },
				refusal: (): string => "the server finds no symbols in the project",
			};
		}
	}

	function sym(name: string, uri: string): ProjectSymbol {
		return { name, kind: 12, container: "", uri, line: 3, character: 4 };
	}

	function names(s: ProjectSymbols): string {
		return s.rows().map((r: SymbolRow): string => s.symbol(r.index).name).join(",");
	}

	function opened(): [ProjectSymbols, Fake, string[]] {
		const notes: string[] = [];
		const s = new ProjectSymbols((uri: string): boolean => uri.startsWith("file:///p/"), (m: string): void => { notes.push(m); }, (): void => {});
		const fake = new Fake();
		s.open(fake.provider());
		return [s, fake, notes];
	}

	test "each query asks the server again, and its answer is filtered by name with the project's symbols first" {
		const [s, fake, _n] = opened();
		assert s.shown() && fake.queries.length == 1 && fake.queries[0] == "";
		fake.answers[0]([sym("shapeArea", "file:///lib/a.h"), sym("Shape", "file:///p/s.h"), sym("draw", "file:///p/s.c")]);
		assert names(s) == "Shape,draw,shapeArea";
		s.query("sha");
		assert fake.queries[1] == "sha" && fake.cancelled.length == 0;
		assert names(s) == "Shape,shapeArea";
		s.query("shar");
		assert fake.cancelled[0] == 2 && names(s) == "shapeArea";
		fake.answers[1]([sym("stale", "file:///p/x.c")]);
		assert names(s) == "shapeArea";
		fake.answers[2]([sym("shapeArea", "file:///lib/a.h"), sym("shared", "file:///p/y.c")]);
		assert names(s) == "shared,shapeArea" && s.rows()[0].positions.length == 4;
	}

	test "a qualified query matches names by its last part, and kinds have names" {
		const [s, fake, _n] = opened();
		s.query("geo::Sha");
		fake.answers[1]([sym("Shape", "file:///p/s.h")]);
		assert names(s) == "Shape" && fake.queries[1] == "geo::Sha";
		assert kindName(23) == "struct" && kindName(22) == "enum member" && kindName(0) == "symbol" && kindName(27) == "symbol";
	}

	test "moving wraps, confirming gives the selected symbol, and a refusal or failure is told" {
		const [s, fake, notes] = opened();
		fake.answers[0]([sym("a", "file:///p/a.c"), sym("b", "file:///p/b.c")]);
		s.move(MenuMove.Previous);
		assert s.selected == 1;
		const picked = s.confirm();
		assert picked !== null && (picked as ProjectSymbol).name == "b" && !s.shown();
		s.open(fake.provider());
		fake.answers[1](null);
		assert notes[0] == "finding symbols in the project failed" && s.shown();
		fake.refuses = true;
		s.query("x");
		assert notes[1] == "the server finds no symbols in the project" && !s.shown();
		s.open(fake.provider());
		assert !s.shown() && notes[2] == "the server finds no symbols in the project";
	}
}
