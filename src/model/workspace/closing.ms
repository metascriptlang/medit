import { OpenFile } from "./workbench";

const NAMES_SHOWN: int32 = 5;
const ECHO_MS: float64 = 300;
const SAVE_ALL: int32 = 0;
const DONT_SAVE: int32 = 1;
const BUTTONS: string[] = ["Save All", "Don't Save", "Cancel"];

export struct CloseQuestion {
	title: string;
	message: string;
	buttons: string[];
}

export interface CloseParts {
	unsaved: () => OpenFile[];
	shown: (key: string) => string;
	saveAll: () => boolean;
	ask: (question: CloseQuestion) => Result<int32, string>;
	tell: (message: string) => void;
	now: () => float64;
}

function listed(names: string[]): string[] {
	const more = names.length - NAMES_SHOWN;
	return more > 0 ? [...names.slice(0, NAMES_SHOWN), `and ${more} more`] : names;
}

function haveChanges(names: string[]): string {
	return `${names.length == 1 ? "has" : "have"} unsaved changes`;
}

export function closeQuestion(names: string[]): CloseQuestion {
	const one = names.length == 1;
	const lost = "They are lost if you don't save them.";
	return {
		title: `${one ? names[0] : `${names.length} files`} ${haveChanges(names)}`,
		message: one ? lost : `${listed(names).join("\n")}\n\n${lost}`,
		buttons: BUTTONS,
	};
}

// Whether the window may close: at once with nothing unsaved, else as the person answers. `ask` gives
// the index of the button pressed; when it cannot show the question, the window says it and closes on
// the second try. Requests that waited behind the question arrive as it closes, and are not asked.
export class Closing {
	private heldAt: float64 | null = null;
	private warnedOf: string = "";

	constructor(private parts: CloseParts) {}

	mayClose(): boolean {
		const files = this.parts.unsaved();
		if (files.length == 0) { return true; }
		if (this.heldAt !== null && this.parts.now() - (this.heldAt as float64) < ECHO_MS) { return false; }
		const may = this.answered(files);
		this.heldAt = this.parts.now();
		return may;
	}

	private answered(files: OpenFile[]): boolean {
		const names = files.map((f: OpenFile): string => this.parts.shown(f.key));
		const answer = this.parts.ask(closeQuestion(names));
		if (!answer.ok) { return this.warned(files, names); }
		return match (answer.value) {
			SAVE_ALL => this.parts.saveAll(),
			DONT_SAVE => true,
			_ => false,
		};
	}

	private warned(files: OpenFile[], names: string[]): boolean {
		const now = files.map((f: OpenFile): string => `${f.key}@${f.editor.doc.version()}`).join("|");
		if (now == this.warnedOf) { return true; }
		this.warnedOf = now;
		this.parts.tell(`${listed(names).join(", ")} ${haveChanges(names)}: closing again drops them`);
		return false;
	}
}

when (testBuild) {
	import { MemoryDisk } from "./testing";
	import { BenchEvents, Workbench } from "./workbench";

	const QUIET: BenchEvents = {
		opened: (file: OpenFile): void => {},
		closed: (file: OpenFile): void => {},
		moved: (): void => {},
		openedBehind: (): void => {},
		revealed: (file: OpenFile, at: int32): void => {},
		told: (message: string): void => {},
	};

	class Window {
		readonly asked: CloseQuestion[] = [];
		readonly told: string[] = [];
		readonly bench: Workbench;
		readonly closing: Closing;
		answer: Result<int32, string> = Result.ok(2);
		saves: int32 = 0;
		saved: boolean = true;
		time: float64 = 0;

		constructor(dirty: string[]) {
			const fake = new MemoryDisk();
			this.bench = new Workbench(fake.disk(), QUIET, "ctrl+s");
			for (const key of ["clean.ms", ...dirty]) {
				fake.put(key, "text\n", "1");
				const _opened = this.bench.open(key);
			}
			for (const key of dirty) { this.type(key); }
			this.closing = new Closing({
				unsaved: (): OpenFile[] => this.bench.unsaved(),
				shown: (key: string): string => `src/${key}`,
				saveAll: (): boolean => {
					this.saves += 1;
					return this.saved;
				},
				ask: (question: CloseQuestion): Result<int32, string> => {
					this.asked.push(question);
					this.time += 60000;
					return this.answer;
				},
				tell: (message: string): void => { this.told.push(message); },
				now: (): float64 => this.time,
			});
		}

		type(key: string): void { (this.bench.file(key) as OpenFile).editor.replaceSelections("x"); }

		closesLater(): boolean {
			this.time += 1000;
			return this.closing.mayClose();
		}
	}

	test "a window with nothing unsaved closes without a question" {
		const w = new Window([]);
		assert w.closesLater() && w.asked.length == 0 && w.told.length == 0;
	}

	test "the question names the files, a few of them and how many more" {
		const one = closeQuestion(["src/a.ms"]);
		assert one.title == "src/a.ms has unsaved changes" && one.message == "They are lost if you don't save them.";
		assert one.buttons.join("|") == "Save All|Don't Save|Cancel";
		const some = closeQuestion(["a.ms", "b.ms"]);
		assert some.title == "2 files have unsaved changes" && some.message == "a.ms\nb.ms\n\nThey are lost if you don't save them.", some.message;
		const many = closeQuestion(["a", "b", "c", "d", "e", "f", "g"]);
		assert many.title == "7 files have unsaved changes" && many.message.startsWith("a\nb\nc\nd\ne\nand 2 more\n\n"), many.message;
	}

	test "Don't Save closes, Cancel and a dialog closed without a button keep the window, and only unsaved files are named" {
		const w = new Window(["a.ms", "b.ms"]);
		assert !w.closesLater() && w.asked.length == 1 && w.asked[0].message.startsWith("src/a.ms\nsrc/b.ms\n\n");
		w.answer = Result.ok(-1);
		assert !w.closesLater() && w.asked.length == 2;
		w.answer = Result.ok(1);
		assert w.closesLater() && w.asked.length == 3 && w.saves == 0 && w.told.length == 0;
	}

	test "Save All closes once every file is stored, and keeps the window when one is refused" {
		const w = new Window(["a.ms"]);
		w.answer = Result.ok(0);
		w.saved = false;
		assert !w.closesLater() && w.saves == 1;
		w.saved = true;
		assert w.closesLater() && w.saves == 2 && w.asked.length == 2;
	}

	test "a request heard right after an answer is held without asking again" {
		const w = new Window(["a.ms"]);
		assert !w.closesLater() && !w.closing.mayClose() && w.asked.length == 1;
		assert !w.closesLater() && w.asked.length == 2;
	}

	test "without a dialog the window says so and closes on the second try, unless the text changed in between" {
		const w = new Window(["a.ms", "b.ms"]);
		w.answer = Result.err("no display");
		assert !w.closesLater() && !w.closing.mayClose();
		assert w.told.join("|") == "src/a.ms, src/b.ms have unsaved changes: closing again drops them", w.told.join("|");
		w.type("a.ms");
		assert !w.closesLater() && w.told.length == 2;
		assert w.closesLater() && w.told.length == 2;
	}
}
