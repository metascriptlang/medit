import { Problem, Severity, Tally } from "./diagnostics";
import { Groups } from "../lists/groupedRows";

export struct FileProblems {
	uri: string;
	problems: Problem[];
}

export struct ProblemList {
	groups: Groups<Problem>;
	tally: Tally;
}

struct Ranked {
	file: FileProblems;
	name: string;
}

function listed(p: Problem): boolean {
	return p.severity == Severity.Error || p.severity == Severity.Warning;
}

function byPlace(a: Problem, b: Problem): number {
	return a.line - b.line || a.character - b.character;
}

export function problemList(found: FileProblems[], name: (uri: string) => string): ProblemList {
	const ranked: Ranked[] = [];
	let errors = 0;
	let warnings = 0;
	for (const f of found) {
		const problems = f.problems.filter((p: Problem): boolean => listed(p));
		if (problems.length == 0) { continue; }
		problems.sort((a: Problem, b: Problem): number => byPlace(a, b));
		for (const p of problems) {
			if (p.severity == Severity.Error) { errors += 1; } else { warnings += 1; }
		}
		ranked.push({ file: { uri: f.uri, problems }, name: name(f.uri) });
	}
	ranked.sort((a: Ranked, b: Ranked): number => a.name < b.name ? -1 : a.name > b.name ? 1 : 0);
	return {
		groups: new Groups<Problem>(ranked.map((r: Ranked): string => r.file.uri), ranked.map((r: Ranked): Problem[] => r.file.problems)),
		tally: { errors, warnings },
	};
}

export function firstLine(message: string): string {
	const end = message.byteIndexOf("\n");
	return end < 0 ? message : message.byteSlice(0, end);
}

function problem(line: int32, character: int32, severity: Severity, message: string): Problem {
	return { line, character, endLine: line, endCharacter: character + 1, severity, message, source: "", unnecessary: false, raw: "" };
}

function plain(uri: string): string { return uri; }

test "files follow their names and each file lists its problems by place" {
	const list = problemList([
		{ uri: "a.ms", problems: [problem(3, 0, Severity.Warning, "w")] },
		{ uri: "c.ms", problems: [problem(9, 2, Severity.Warning, "late"), problem(9, 1, Severity.Error, "e2"), problem(1, 0, Severity.Error, "e1")] },
		{ uri: "b.ms", problems: [problem(0, 0, Severity.Error, "b")] },
	], plain);
	const g = list.groups;
	assert g.keys.length == 3 && g.keys[0] == "a.ms" && g.keys[1] == "b.ms" && g.keys[2] == "c.ms";
	const c = g.items[2];
	assert c[0].message == "e1" && c[1].message == "e2" && c[2].message == "late";
	assert g.count == 5 && list.tally.errors == 3 && list.tally.warnings == 2;
}

test "information and hints stay out, and a file left with none is dropped" {
	const list = problemList([
		{ uri: "a.ms", problems: [problem(0, 0, Severity.Hint, "h"), problem(1, 0, Severity.Information, "i")] },
		{ uri: "b.ms", problems: [problem(0, 0, Severity.Hint, "h"), problem(2, 0, Severity.Warning, "w")] },
		{ uri: "c.ms", problems: [] },
	], plain);
	assert list.groups.keys.length == 1 && list.groups.items[0].length == 1 && list.groups.count == 1;
	assert problemList([], plain).groups.count == 0;
}

test "the order of files follows the names given, not the uris" {
	const list = problemList([
		{ uri: "file:///z", problems: [problem(0, 0, Severity.Error, "z")] },
		{ uri: "file:///y", problems: [problem(0, 0, Severity.Error, "y")] },
	], (uri: string): string => uri == "file:///z" ? "a.ms" : "b.ms");
	assert list.groups.keys[0] == "file:///z";
}

test "the problems are grouped under their files, in the files' order" {
	const list = problemList([
		{ uri: "a", problems: [problem(0, 0, Severity.Error, "1"), problem(1, 0, Severity.Error, "2")] },
		{ uri: "b", problems: [problem(0, 0, Severity.Warning, "3")] },
	], plain);
	const g = list.groups;
	assert g.rowCount() == 5 && g.rowOf(2) == 4 && g.keyOf(2) == "b" && g.item(1).message == "2";
}

test "a message shows its first line" {
	assert firstLine("one\ntwo") == "one" && firstLine("only") == "only" && firstLine("") == "";
}
