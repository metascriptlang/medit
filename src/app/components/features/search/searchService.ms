import { Accessor, createSignal } from "../../../../../../neon/src/core/signal";
import { createMemo } from "../../../../../../neon/src/core/memo";
import { Query } from "../../../../model/navigation/find";
import { MenuMove } from "../../../../model/lists/menu";
import { Groups } from "../../../../model/lists/groupedRows";
import { Hit, ProjectResults, hitGroups, sameQuery, steppedHit } from "../../../../model/workspace/projectSearch";

export interface SearchService {
	results: Accessor<ProjectResults | null>;
	groups: Accessor<Groups<Hit>>;
	selected: Accessor<int32>;
	stale: (q: Query) => boolean;
	run: (q: Query) => void;
	move: (m: MenuMove) => void;
	pick: (k: int32) => void;
	openSelected: () => void;
	step: (forward: boolean) => boolean;
}

// The last search's results and its selected hit, which F3 steps through while the panel is open.
export function createSearchService(
	open: Accessor<boolean>,
	search: (q: Query) => ProjectResults,
	onOpen: (key: string, hit: Hit) => void,
): SearchService {
	const [results, setResults] = createSignal<ProjectResults | null>(null);
	const [selected, setSelected] = createSignal<int32>(-1);
	const groups = createMemo<Groups<Hit>>((): Groups<Hit> => {
		const r = results();
		return hitGroups(r === null ? { files: [], matches: 0, limitReached: false } : r as ProjectResults);
	});
	let ran: Query | null = null;
	let opened = false;

	const openAt = (k: int32): void => {
		if (k < 0) { return; }
		opened = true;
		onOpen(groups().keyOf(k), groups().item(k));
	};

	return {
		results,
		groups,
		selected,
		stale: (q: Query): boolean => !sameQuery(ran, q),
		run: (q: Query): void => {
			if (q.text.byteLength == 0) { return; }
			const found = search(q);
			ran = q;
			opened = false;
			setResults(found);
			setSelected(found.matches > 0 ? 0 : -1);
		},
		move: (m: MenuMove): void => {
			if (groups().count > 0) { setSelected(groups().moved(selected(), m)); }
		},
		pick: (k: int32): void => {
			setSelected(k);
			openAt(k);
		},
		openSelected: (): void => { openAt(selected()); },
		step: (forward: boolean): boolean => {
			if (!open() || groups().count == 0) { return false; }
			const k = steppedHit(groups(), selected(), opened, forward);
			setSelected(k);
			openAt(k);
			return true;
		},
	};
}

when (testBuild) {
	import { flush } from "../../../../../../neon/src/core/runtime";

	test "a search selects its first hit, F3 opens it and then the next, and nothing steps while closed" {
		const [open, setOpen] = createSignal<boolean>(true);
		const hit = (line: int32): Hit => ({ line, from: 0, to: 3, text: "cat", textFrom: 0 });
		const opened: string[] = [];
		const s = createSearchService(open, (q: Query): ProjectResults => ({
			files: [{ key: "a.ms", hits: [hit(0), hit(4)] }, { key: "b.ms", hits: [hit(9)] }],
			matches: 3,
			limitReached: false,
		}), (key: string, h: Hit): void => { opened.push(`${key}:${h.line}`); });
		const q: Query = { text: "cat", caseSensitive: false, wholeWord: false };
		assert s.stale(q);
		s.run(q);
		flush();
		assert !s.stale(q) && s.selected() == 0 && s.groups().count == 3;
		for (const forward of [true, true, false]) {
			assert s.step(forward);
			flush();
		}
		assert opened.join(" ") == "a.ms:0 a.ms:4 a.ms:0";
		s.move(MenuMove.Last);
		flush();
		assert s.selected() == 2;
		s.pick(1);
		assert opened[opened.length - 1] == "a.ms:4";
		setOpen(false);
		flush();
		assert !s.step(true);
	}
}
