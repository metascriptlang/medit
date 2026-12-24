import { Change, Edit, changeUndoneBy } from "./edit";
import { Selections, sameSelections } from "./selection";

export struct Step {
	id: int32;
	by: int32;
	atCursors: boolean;
	edits: Edit[];
	before: Selections;
	after: Selections;
}

export interface View {
	follow: (changes: Change[]) => void;
	changed: () => void;
}

export class History {
	private views: Map<int32, View> = new Map<int32, View>();
	private joined: int32 = 0;
	private writer: int32 = 0;
	private undos: Vec<Step> = [];
	private redos: Vec<Step> = [];
	private lastGroup: string = "";
	private savedStep: int32 = 0;

	join(view: View): int32 {
		this.joined += 1;
		this.views.set(this.joined, view);
		return this.joined;
	}

	leave(id: int32): void { this.views.delete(id); }

	refuseOpen(who: string): void {
		if (this.writer != 0) { throw new Error(`Editor.${who}: a transaction is open`); }
	}

	private refuseClosed(by: int32, who: string): void {
		if (!this.views.has(by)) { throw new Error(`Editor.${who}: this editor was closed`); }
	}

	open(by: int32): void {
		this.refuseOpen("begin");
		this.refuseClosed(by, "begin");
		this.writer = by;
	}

	close(step: Step, group: string): void {
		this.writer = 0;
		if (step.edits.length == 0) { return; }
		const last = this.undos.length - 1;
		if (group != "" && group == this.lastGroup && last >= 0 && this.undos[last].by == step.by &&
			this.undos[last].after.sameSelections(step.before)) {
			for (const e of step.edits) { this.undos[last].edits.push(e); }
			this.undos[last].after = step.after;
		} else {
			this.undos.push(step);
		}
		this.lastGroup = group;
		this.redos = [];
		this.follow(step.by, step.edits);
	}

	travel(by: int32, back: boolean, splice: (edit: Edit) => Edit): Step | null {
		const who = back ? "undo" : "redo";
		this.refuseOpen(who);
		this.refuseClosed(by, who);
		if ((back ? this.undos.length : this.redos.length) == 0) { return null; }
		const step = back ? this.undos.pop() : this.redos.pop();
		const edits: Edit[] = [];
		for (let i = step.edits.length - 1; i >= 0; i--) { edits.push(splice(step.edits[i])); }
		const turned: Step = { ...step, edits, before: step.after, after: step.before };
		if (back) { this.redos.push(turned); } else { this.undos.push(turned); }
		this.lastGroup = "";
		this.follow(by, edits);
		return turned;
	}

	private follow(by: int32, undoing: Edit[]): void {
		if (this.views.size < 2) { return; }
		const changes = undoing.map(changeUndoneBy);
		for (const [id, view] of this.views) {
			if (id != by) { view.follow(changes); }
		}
	}

	tell(): void {
		for (const [id, view] of [...this.views]) {
			if (this.views.has(id)) { view.changed(); }
		}
	}

	private topStep(): int32 {
		return this.undos.length == 0 ? 0 : this.undos[this.undos.length - 1].id;
	}

	markSaved(): void {
		this.savedStep = this.topStep();
		this.lastGroup = "";
	}

	markUnsaved(): void { this.savedStep = -1; }

	isDirty(): boolean { return this.topStep() != this.savedStep; }
	canUndo(): boolean { return this.undos.length > 0; }
	canRedo(): boolean { return this.redos.length > 0; }
}
