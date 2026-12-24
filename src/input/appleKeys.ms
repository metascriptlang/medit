// The keys a command has on a Mac or an iPad, these and no others, where the other platforms' keys
// with command in place of control would not do: the text system, the menu bar or the system owns
// such a chord, or Option and a character type another one.
const APPLE_KEYS: Array<[string, string]> = [
	["meta+ArrowLeft", "home"], ["Home", "home"], ["meta+ArrowRight", "end"], ["End", "end"],
	["meta+shift+ArrowLeft", "selectHome"], ["shift+Home", "selectHome"],
	["meta+shift+ArrowRight", "selectEnd"], ["shift+End", "selectEnd"],
	["meta+ArrowUp", "docStart"], ["meta+shift+ArrowUp", "selectDocStart"],
	["meta+ArrowDown", "docEnd"], ["meta+shift+ArrowDown", "selectDocEnd"],
	["alt+ArrowLeft", "wordLeft"], ["alt+shift+ArrowLeft", "selectWordLeft"],
	["alt+ArrowRight", "wordRight"], ["alt+shift+ArrowRight", "selectWordRight"],
	["alt+Backspace", "deleteWordLeft"], ["alt+shift+Backspace", "deleteWordLeft"],
	["alt+Delete", "deleteWordRight"], ["alt+shift+Delete", "deleteWordRight"],
	["meta+Backspace", "deleteToRowStart"], ["meta+shift+Backspace", "deleteToRowStart"],
	["meta+Delete", "deleteToRowEnd"], ["meta+shift+Delete", "deleteToRowEnd"],
	["Delete", "delete"], ["shift+Delete", "delete"], ["meta+x", "cut"], ["meta+shift+z", "redo"],
	["meta+g", "findNext"], ["F3", "findNext"], ["meta+shift+g", "findPrev"], ["shift+F3", "findPrev"],
	["ctrl+g", "goToLine"], ["meta+alt+f", "replace"], ["meta+p", "quickOpen"],
	["ctrl+-", "goBack"], ["ctrl+shift+-", "goForward"],
	["ctrl+meta+shift+ArrowRight", "expandSelection"], ["ctrl+meta+shift+ArrowLeft", "shrinkSelection"],
	["ctrl+PageUp", "scrollLineUp"], ["ctrl+PageDown", "scrollLineDown"],
	["ctrl+m", "moveToEnclosingBracket"], ["ctrl+Space", "showCompletions"], ["alt+Escape", "showCompletions"],
	["ctrl+Tab", "switchTabs"], ["ctrl+shift+Tab", "switchTabsBack"],
	["meta+shift+]", "nextTab"], ["meta+shift+[", "previousTab"],
	["meta+alt+[", "fold"], ["meta+alt+]", "unfoldLines"],
	["ctrl+1", "activateTab1"], ["ctrl+2", "activateTab2"], ["ctrl+3", "activateTab3"], ["ctrl+4", "activateTab4"], ["ctrl+5", "activateTab5"], ["ctrl+6", "activateTab6"], ["ctrl+7", "activateTab7"], ["ctrl+8", "activateTab8"], ["ctrl+9", "activateTab9"],
	["ctrl+0", "lastTab"],
	["meta+alt+z", "toggleWrap"], ["meta+shift+i", "format"], ["meta+k meta+/", "toggleBlockComments"],
	["meta+alt+Backspace", "deleteSubwordLeft"], ["meta+alt+Delete", "deleteSubwordRight"],
];

export function appleBindings(others: Array<[string, string]>): Array<[string, string]> {
	const own = new Set<string>();
	const bindings: Array<[string, string]> = [];
	for (const [sequence, command] of APPLE_KEYS) {
		own.add(command);
		bindings.push([sequence, command]);
	}
	for (const [sequence, command] of others) {
		if (!own.has(command)) { bindings.push([sequence.replaceAll("ctrl+", "meta+"), command]); }
	}
	return bindings;
}

function appleSign(part: string): string {
	return match (part) {
		"ctrl" => "⌃",
		"alt" => "⌥",
		"shift" => "⇧",
		"meta" => "⌘",
		"ArrowLeft" => "←",
		"ArrowRight" => "→",
		"ArrowUp" => "↑",
		"ArrowDown" => "↓",
		"Backspace" => "⌫",
		"Delete" => "⌦",
		"Enter" => "↩",
		"Escape" => "⎋",
		"Tab" => "⇥",
		"Home" => "↖",
		"End" => "↘",
		"PageUp" => "⇞",
		"PageDown" => "⇟",
		_ when part.length == 1 => part.toUpperCase(),
		_ => part,
	};
}

export function appleLabel(sequence: string): string {
	return sequence.split(" ").map((chord: string): string => {
		const parts = chord.split("+");
		const held = ["ctrl", "alt", "shift", "meta"].filter((m: string): boolean => parts.includes(m));
		return [...held, parts[parts.length - 1]].map(appleSign).join("");
	}).join(" ");
}

test "a label writes the modifiers in the menus' order, a letter in upper case and a named key by its sign" {
	assert appleLabel("meta+shift+p") == "⇧⌘P" && appleLabel("ctrl+meta+shift+ArrowRight") == "⌃⇧⌘→";
	assert appleLabel("meta+k meta+/") == "⌘K ⌘/" && appleLabel("alt+Escape") == "⌥⎋";
	assert appleLabel("ctrl+-") == "⌃-" && appleLabel("ctrl+Space") == "⌃Space" && appleLabel("F12") == "F12";
}
