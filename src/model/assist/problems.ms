import { Problem, Severity, Tally } from "./diagnostics";

export struct FileProblems {
	uri: string;
	problems: Problem[];
}

export struct ProblemList {
	files: FileProblems[];
	count: int32;
	tally: Tally;
}

export struct Located {
	uri: string;
	problem: Problem;
	row: int32;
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
	return { files: ranked.map((r: Ranked): FileProblems => r.file), count: errors + warnings, tally: { errors, warnings } };
}

export function rowCount(list: ProblemList): int32 {
	return (list.files.length as int32) + list.count;
}

export function located(list: ProblemList, k: int32): Located {
	let row = 0;
	let left = k;
	for (const f of list.files) {
		const n = f.problems.length as int32;
		if (left >= 0 && left < n) { return { uri: f.uri, problem: f.problems[left], row: row + 1 + left }; }
		left -= n;
		row += 1 + n;
	}
	throw new Error(`problems: no problem ${k} among ${list.count}`);
}

export function problemOfRow(list: ProblemList, row: int32): int32 {
	let first = 0;
	let at = 0;
	for (const f of list.files) {
		const n = f.problems.length as int32;
		if (row >= at && row <= at + n) { return first + Math.max(0, row - at - 1); }
		at += 1 + n;
		first += n;
	}
	return -1;
}

export function stepped(list: ProblemList, k: int32, forward: boolean): int32 {
	if (list.count == 0) { return -1; }
	if (k < 0) { return forward ? 0 : list.count - 1; }
	return (k + (forward ? 1 : list.count - 1)) % list.count;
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
	assert list.files.length == 3 && list.files[0].uri == "a.ms" && list.files[1].uri == "b.ms" && list.files[2].uri == "c.ms";
	const c = list.files[2].problems;
	assert c[0].message == "e1" && c[1].message == "e2" && c[2].message == "late";
	assert list.count == 5 && list.tally.errors == 3 && list.tally.warnings == 2;
}

test "information and hints stay out, and a file left with none is dropped" {
	const list = problemList([
		{ uri: "a.ms", problems: [problem(0, 0, Severity.Hint, "h"), problem(1, 0, Severity.Information, "i")] },
		{ uri: "b.ms", problems: [problem(0, 0, Severity.Hint, "h"), problem(2, 0, Severity.Warning, "w")] },
		{ uri: "c.ms", problems: [] },
	], plain);
	assert list.files.length == 1 && list.files[0].problems.length == 1 && list.count == 1;
	assert problemList([], plain).count == 0;
}

test "the order of files follows the names given, not the uris" {
	const list = problemList([
		{ uri: "file:///z", problems: [problem(0, 0, Severity.Error, "z")] },
		{ uri: "file:///y", problems: [problem(0, 0, Severity.Error, "y")] },
	], (uri: string): string => uri == "file:///z" ? "a.ms" : "b.ms");
	assert list.files[0].uri == "file:///z";
}

test "a problem sits on the row after its file's row, and a file's row picks its first problem" {
	const list = problemList([
		{ uri: "a", problems: [problem(0, 0, Severity.Error, "1"), problem(1, 0, Severity.Error, "2")] },
		{ uri: "b", problems: [problem(0, 0, Severity.Warning, "3")] },
	], plain);
	assert rowCount(list) == 5;
	assert located(list, 0).row == 1 && located(list, 1).row == 2 && located(list, 2).row == 4 && located(list, 2).uri == "b";
	assert located(list, 1).problem.message == "2";
	assert problemOfRow(list, 0) == 0 && problemOfRow(list, 2) == 1 && problemOfRow(list, 3) == 2 && problemOfRow(list, 4) == 2;
	assert problemOfRow(list, 5) == -1;
	assert stepped(list, 2, true) == 0 && stepped(list, 0, false) == 2 && stepped(list, -1, true) == 0 && stepped(list, -1, false) == 2;
	let refused = false;
	try { const _l = located(list, 3); } catch (e) { refused = true; }
	assert refused;
}

test "a message shows its first line" {
	assert firstLine("one\ntwo") == "one" && firstLine("only") == "only" && firstLine("") == "";
}
