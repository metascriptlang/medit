import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { onCleanup } from "../../../../../../neon/src/core/cleanup";
import { Switcher, SWITCHER_DELAY_MS } from "../../../../model/workspace/switcher";

export const SWITCHER_SHOW_MS: int32 = (SWITCHER_DELAY_MS as int32) + 20;

export interface TabSwitch {
	shown: Accessor<boolean>;
	keys: Accessor<string[]>;
	selected: Accessor<int32>;
	step: (last: boolean) => void;
	keyUp: (ctrl: boolean) => void;
}

// Ctrl+tab over the tabs in the order they were used: each press steps, the list shows once ctrl
// is held a moment, and letting go of ctrl opens the selected tab through `onPick`.
export function createTabSwitch(recent: () => string[], onPick: (key: string) => void, now: () => float64): TabSwitch {
	const switcher = new Switcher();
	const [shown, setShown] = createSignal<boolean>(false);
	const [keys, setKeys] = createSignal<string[]>([]);
	const [selected, setSelected] = createSignal<int32>(0);
	let timer = -1;
	const stopTimer = (): void => {
		if (timer >= 0) { clearTimeout(timer); }
		timer = -1;
	};
	const settled = (): void => {
		setShown(switcher.shown(now()));
		setSelected(switcher.selected);
	};
	onCleanup(stopTimer);
	return {
		shown,
		keys,
		selected,
		step: (last: boolean): void => {
			if (switcher.holding()) {
				switcher.move(!last);
			} else {
				const order = recent();
				setKeys(order);
				switcher.open(order.length as int32, last, now());
				stopTimer();
				timer = setTimeout((): void => {
					timer = -1;
					settled();
				}, SWITCHER_SHOW_MS) as int32;
			}
			settled();
		},
		keyUp: (ctrl: boolean): void => {
			if (ctrl || !switcher.holding()) { return; }
			const picked = switcher.released();
			stopTimer();
			settled();
			if (picked !== null && (picked as int32) < keys().length) { onPick(keys()[picked as int32]); }
		},
	};
}

when (testBuild) {
	import { createRoot } from "../../../../../../neon/src/core/owner";
	import { flush } from "../../../../../../neon/src/core/runtime";

	test "ctrl+tab steps through the recent tabs, shows them once held, and letting go of ctrl picks one" {
		let clock = 0.0;
		const picked: string[] = [];
		const [s, dispose] = createRoot<[TabSwitch, () => void]>((d: () => void): [TabSwitch, () => void] =>
			[createTabSwitch((): string[] => ["c", "b", "a"], (key: string): void => { picked.push(key); }, (): float64 => clock), d]);
		s.step(false);
		flush();
		assert !s.shown() && s.selected() == 1 && s.keys().join(",") == "c,b,a";
		clock = 400;
		s.step(false);
		flush();
		assert s.shown() && s.selected() == 2;
		s.keyUp(true);
		assert picked.length == 0;
		s.keyUp(false);
		flush();
		assert !s.shown() && picked.join(",") == "a";
		s.keyUp(false);
		assert picked.length == 1;
		dispose();
	}

	test "ctrl+shift+tab starts from the least recent tab, and with no tab nothing is picked" {
		const picked: string[] = [];
		let order: string[] = ["c", "b", "a"];
		const [s, dispose] = createRoot<[TabSwitch, () => void]>((d: () => void): [TabSwitch, () => void] =>
			[createTabSwitch((): string[] => order, (key: string): void => { picked.push(key); }, (): float64 => 0), d]);
		s.step(true);
		flush();
		assert s.selected() == 2;
		s.keyUp(false);
		order = [];
		s.step(false);
		s.keyUp(false);
		assert picked.join(",") == "a";
		dispose();
	}
}
