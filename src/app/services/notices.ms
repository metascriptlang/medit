import { Accessor, createSignal } from "../../../../neon/src/core/signal";
import { createContext, useContext } from "../../../../neon/src/render/context";

export interface Notices {
	notice: Accessor<string>;
	tell: (message: string) => void;
}

export const NoticeContext = createContext<Notices>();

export function useNotices(): Notices {
	return useContext(NoticeContext);
}

// Messages for the person: each goes to the active tab's status line through `toPane`, and the
// ones no pane takes stay in `notice` until the next.
export function createNotices(toPane: (message: string) => boolean): Notices {
	const [notice, setNotice] = createSignal<string>("", { equals: false });
	return {
		notice,
		tell: (message: string): void => {
			if (!toPane(message)) { setNotice(message); }
		},
	};
}

when (testBuild) {
	import { flush } from "../../../../neon/src/core/runtime";

	test "a message goes to the pane while one takes it, and stays as the notice when none does" {
		let pane = true;
		const taken: string[] = [];
		const notices = createNotices((message: string): boolean => {
			if (pane) { taken.push(message); }
			return pane;
		});
		notices.tell("saved");
		flush();
		assert taken.join("|") == "saved" && notices.notice() == "";
		pane = false;
		notices.tell("cannot read a.ms");
		flush();
		assert taken.length == 1 && notices.notice() == "cannot read a.ms";
	}
}
