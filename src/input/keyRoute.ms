import { KeyPress, Keymap, Outcome } from "./keymap";

// A keymap that takes keys ahead of the default one while what it acts on shows.
export struct Layer {
	keys: Keymap;
	active: boolean;
}

export enum Take {
	Run,
	Insert,
	Held,
	Nothing,
}

// Who takes a key: a command to run, the text to insert, a command that a held key does not run
// again, or nothing; `by` is the layer that ran it, -1 for the default keymap or none; `passed`
// lists the active layers that saw the key and let it through, in order.
export struct Route {
	take: Take;
	command: string;
	by: int32;
	passed: int32[];
}

export function printable(text: string): boolean {
	return text.length > 0 && text.charCodeAt(0) >= 32 && text.charCodeAt(0) != 127;
}

// The first active layer bound to the key runs it, unless the default keymap is in the middle of
// a chord; else the default keymap runs it, or the key's printable text is inserted, unless command
// is held.
export function routed(layers: Layer[], main: Keymap, key: KeyPress, text: string): Route {
	const passed: int32[] = [];
	if (main.pendingChords() == "") {
		for (let i = 0; i < (layers.length as int32); i++) {
			if (!layers[i].active) { continue; }
			const r = layers[i].keys.feed(key);
			if (r.outcome == Outcome.Run) { return { take: Take.Run, command: r.command, by: i, passed }; }
			passed.push(i);
		}
	}
	const r = main.feed(key);
	if (r.outcome == Outcome.Run) { return { take: Take.Run, command: r.command, by: -1, passed }; }
	if (r.outcome == Outcome.Held) { return { take: Take.Held, command: r.command, by: -1, passed }; }
	if (r.outcome == Outcome.Unbound && !key.meta && printable(text)) { return { take: Take.Insert, command: "", by: -1, passed }; }
	return { take: Take.Nothing, command: "", by: -1, passed };
}

when (testBuild) {
	import { completionKeymap, defaultKeymap, listKeymap } from "./keymap";

	function key(k: string, ctrl: boolean): KeyPress {
		return { key: k, ctrl, alt: false, shift: false, meta: false };
	}

	test "the first active layer bound to a key runs it, and the layers before it let it through" {
		const layers: Layer[] = [{ keys: listKeymap(), active: true }, { keys: completionKeymap(), active: true }];
		const r = routed(layers, defaultKeymap(), key("Tab", false), "\t");
		assert r.take == Take.Run && r.command == "confirmCompletion" && r.by == 1 && r.passed.length == 1 && r.passed[0] == 0;
		const down = routed(layers, defaultKeymap(), key("ArrowDown", false), "");
		assert down.command == "listNext" && down.by == 0 && down.passed.length == 0;
	}

	test "an inactive layer sees nothing, and an unbound printable key is typed" {
		const layers: Layer[] = [{ keys: completionKeymap(), active: false }];
		const tab = routed(layers, defaultKeymap(), key("ArrowDown", false), "");
		assert tab.take == Take.Run && tab.command != "completionNext" && tab.by == -1 && tab.passed.length == 0;
		const typed = routed(layers, defaultKeymap(), key("x", false), "x");
		assert typed.take == Take.Insert;
		assert routed(layers, defaultKeymap(), { ...key("j", false), meta: true }, "j").take == Take.Nothing;
		assert routed(layers, defaultKeymap(), key("F24", false), "").take == Take.Nothing;
		assert !printable("\u007f") && !printable("") && printable("é");
	}

	test "a chord the default keymap is in the middle of goes on there, past the layers" {
		const main = defaultKeymap();
		const layers: Layer[] = [{ keys: completionKeymap(), active: true }];
		const first = routed(layers, main, key("k", true), "");
		assert first.take == Take.Nothing && main.pendingChords() == "ctrl+k";
		const second = routed(layers, main, key("Escape", false), "");
		assert second.passed.length == 0 && main.pendingChords() == "";
	}
}
