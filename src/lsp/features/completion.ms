import { Bias, Document, Edit, TextRange } from "../../model/core/document";
import { Completion } from "../../model/assist/completion";
import { snippetText } from "../../model/assist/snippet";
import { wordAround } from "../../model/core/motion";
import { present, quoted, tagged, withField } from "../protocol/json";
import { documentationOf } from "../protocol/markup";
import { rangeOf } from "../protocol/position";
import { Requests, positionParams, spanIn, textEdits } from "../requests";

const AS_IS: int32 = 1;
const ADJUST_INDENTATION: int32 = 2;
const DEPRECATED: int32 = 1;
const SNIPPET: int32 = 2;
const INVOKED: int32 = 1;
const TRIGGER_CHARACTER: int32 = 2;

// One completion item, its offsets as the document is now; null when a range of it names
// text the server saw that is no longer kept. `here` is where completion was asked, now.
function completionOf(r: Requests, doc: Document, version: int32, item: JsonValue, defaults: JsonValue, here: int32): Completion | null {
	const label = item.getDynamicField("label").asString();
	const edit = item.getDynamicField("textEdit");
	const defaultRange = defaults.getDynamicField("editRange");
	const inserted = item.getDynamicField("insertText");
	const textEditText = item.getDynamicField("textEditText");
	let newText = present(inserted) ? inserted.asString() : label;
	if (present(edit)) { newText = edit.getDynamicField("newText").asString(); }
	else if (present(defaultRange) && present(textEditText)) { newText = textEditText.asString(); }
	const ranges = present(edit) ? edit : defaultRange;
	let replaceFrom: int32 = 0;
	let replaceTo: int32 = 0;
	let insertTo: int32 | null = null;
	const replace = ranges.getDynamicField("replace");
	const plain = present(edit) ? edit.getDynamicField("range") : defaultRange;
	if (present(replace)) {
		const s = spanIn(r, doc, version, rangeOf(replace), Bias.Left, Bias.Right);
		const i = spanIn(r, doc, version, rangeOf(ranges.getDynamicField("insert")), Bias.Left, Bias.Right);
		if (s === null || i === null) { return null; }
		replaceFrom = (s as TextRange).from;
		replaceTo = (s as TextRange).to;
		insertTo = (i as TextRange).to;
	} else if (present(plain)) {
		const s = spanIn(r, doc, version, rangeOf(plain), Bias.Left, Bias.Right);
		if (s === null) { return null; }
		replaceFrom = (s as TextRange).from;
		replaceTo = (s as TextRange).to;
	} else {
		const [from, to] = wordAround(doc, here);
		replaceFrom = from;
		replaceTo = to;
		insertTo = here;
	}
	const format = item.getDynamicField("insertTextFormat").asInt32(defaults.getDynamicField("insertTextFormat").asInt32(1));
	if (format == SNIPPET) { newText = snippetText(newText); }
	const extra = textEdits(r, doc, version, item.getDynamicField("additionalTextEdits"));
	if (extra === null) { return null; }
	const filterText = item.getDynamicField("filterText");
	const sortText = item.getDynamicField("sortText");
	const defaultData = defaults.getDynamicField("data");
	const raw = stringify(item);
	const now = doc.version();
	return {
		label,
		detail: item.getDynamicField("detail").asString(),
		documentation: documentationOf(item.getDynamicField("documentation")),
		filterText: present(filterText) ? filterText.asString() : label,
		sortText: present(sortText) ? sortText.asString() : null,
		kind: item.getDynamicField("kind").asInt32(0),
		deprecated: item.getDynamicField("deprecated").asBoolean(false) || tagged(item.getDynamicField("tags"), DEPRECATED),
		newText,
		replaceFrom,
		replaceTo,
		insertTo,
		at: now,
		extra: extra as Edit[],
		extraAt: now,
		resolved: false,
		asIs: item.getDynamicField("insertTextMode").asInt32(defaults.getDynamicField("insertTextMode").asInt32(ADJUST_INDENTATION)) == AS_IS,
		raw: present(defaultData) && !present(item.getDynamicField("data")) ? withField(raw, "data", stringify(defaultData)) : raw,
	};
}

// Asks for completions at `offset`. `trigger` is the trigger character typed, or null when
// the person asked or typed a word character. The list given to `done` is incomplete when
// the server said so, or when an item named text no longer kept.
export function completion(r: Requests, doc: Document, offset: int32, trigger: string | null, done: (items: Completion[], incomplete: boolean) => void): int32 {
	if (!r.provides("completionProvider")) { return -1; }
	const asked = doc.version();
	const context = trigger === null ? `{"triggerKind":${INVOKED}}`
		: `{"triggerKind":${TRIGGER_CHARACTER},"triggerCharacter":${quoted(trigger as string)}}`;
	const resolvable = r.option("completionProvider", "resolveProvider");
	const params = withField(positionParams(r, doc, offset), "context", context);
	return r.request(doc, "textDocument/completion", params, (result: JsonValue, version: int32): void => {
		const here = doc.offsetSince(asked, offset, Bias.Right);
		if (here === null) {
			done([], false);
			return;
		}
		const listed = result.kind == JsonKind.Array;
		const list = listed ? result : result.getDynamicField("items");
		let incomplete = !listed && result.getDynamicField("isIncomplete").asBoolean(false);
		const defaults = listed ? jsonNull() : result.getDynamicField("itemDefaults");
		const items: Completion[] = [];
		for (let i = 0; i < list.length(); i++) {
			const c = completionOf(r, doc, version, list.at(i), defaults, here as int32);
			if (c === null) { incomplete = true; }
			else { items.push({ ...(c as Completion), resolved: !resolvable }); }
		}
		done(items, incomplete);
	}, (message: string): void => { done([], false); });
}

// Fills in what the server left out of a completion until it was chosen or shown. `done`
// gets the item marked resolved even when the server fails to answer, so it is asked once.
export function resolve(r: Requests, doc: Document, item: Completion, done: (resolved: Completion) => void): int32 {
	const settled: Completion = { ...item, resolved: true };
	const id = r.request(doc, "completionItem/resolve", item.raw, (result: JsonValue, version: int32): void => {
		const detail = result.getDynamicField("detail");
		const documentation = result.getDynamicField("documentation");
		const added = result.getDynamicField("additionalTextEdits");
		const extra = present(added) ? textEdits(r, doc, version, added) : null;
		done({
			...settled,
			detail: present(detail) ? detail.asString() : item.detail,
			documentation: present(documentation) ? documentationOf(documentation) : item.documentation,
			extra: extra === null ? item.extra : extra as Edit[],
			extraAt: extra === null ? item.extraAt : doc.version(),
		});
	}, (message: string): void => { done(settled); });
	if (id < 0) { done(settled); }
	return id;
}

when (testBuild) {
	import { failure, reply, serving } from "../testing";

	test "a completion with no edit replaces the word around where it was asked, as the text is now" {
		const [server, wire, d] = serving("con;");
		let got: Completion[] = [];
		let more = true;
		const id = completion(server.requests, d, 3, null, (items: Completion[], incomplete: boolean): void => {
			got = items;
			more = incomplete;
		});
		assert wire.last().includes("\"context\":{\"triggerKind\":1}}");
		const _e = d.splice({ from: 3, to: 3, text: "s" });
		server.receive(reply(id, "[{\"label\":\"console\",\"kind\":6,\"insertText\":\"console\",\"sortText\":\"11\",\"tags\":[1]}]"));
		assert got.length == 1 && !more;
		const c = got[0];
		assert c.newText == "console" && c.replaceFrom == 0 && c.replaceTo == 4 && c.insertTo == 4;
		assert c.at == d.version() && c.sortText == "11" && c.kind == 6 && c.deprecated && !c.resolved;
		const _t = completion(server.requests, d, 4, ".", (items: Completion[], incomplete: boolean): void => {});
		assert wire.last().includes("\"context\":{\"triggerKind\":2,\"triggerCharacter\":\".\"}}");
	}

	test "a completion list's defaults give the ranges, the text, its indent mode and the data sent back to resolve" {
		const [server, wire, d] = serving("x.lo\n");
		let got: Completion[] = [];
		let more = false;
		const id = completion(server.requests, d, 4, null, (items: Completion[], incomplete: boolean): void => {
			got = items;
			more = incomplete;
		});
		server.receive(reply(id, "{\"isIncomplete\":true,\"itemDefaults\":{"
			+ "\"editRange\":{\"insert\":{\"start\":{\"line\":0,\"character\":2},\"end\":{\"line\":0,\"character\":4}},"
			+ "\"replace\":{\"start\":{\"line\":0,\"character\":2},\"end\":{\"line\":0,\"character\":4}}},"
			+ "\"insertTextFormat\":2,\"insertTextMode\":1,\"data\":{\"n\":1}},\"items\":["
			+ "{\"label\":\"log\",\"textEditText\":\"log(${1:x})$0\"},"
			+ "{\"label\":\"b\",\"textEdit\":{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":1}},\"newText\":\"b\"},"
			+ "\"additionalTextEdits\":[{\"range\":{\"start\":{\"line\":0,\"character\":0},\"end\":{\"line\":0,\"character\":0}},\"newText\":\"use\\n\"}],"
			+ "\"insertTextFormat\":1,\"insertTextMode\":2,\"data\":{\"own\":2}}]}"));
		assert got.length == 2 && more;
		assert got[0].newText == "log(x)" && got[0].replaceFrom == 2 && got[0].replaceTo == 4 && got[0].insertTo == 4;
		assert got[0].raw.includes("\"data\":{\"n\":1}") && got[0].asIs && !got[1].asIs;
		assert got[1].newText == "b" && got[1].replaceFrom == 0 && got[1].replaceTo == 1 && got[1].insertTo === null;
		assert got[1].extra.length == 1 && got[1].extra[0].text == "use\n" && got[1].raw.includes("\"own\":2") && !got[1].raw.includes("\"n\":1");
		let resolved: Completion | null = null;
		const rid = resolve(server.requests, d, got[0], (c: Completion): void => { resolved = c; });
		assert wire.last().includes("completionItem/resolve") && wire.last().includes("\"n\":1");
		server.receive(reply(rid, "{\"label\":\"log\",\"documentation\":{\"kind\":\"plaintext\",\"value\":\"a*b\"},"
			+ "\"additionalTextEdits\":[{\"range\":{\"start\":{\"line\":1,\"character\":0},\"end\":{\"line\":1,\"character\":0}},\"newText\":\"z\"}]}"));
		assert resolved !== null;
		if (resolved !== null) {
			const c = resolved as Completion;
			assert c.resolved && c.documentation == "a\\*b" && c.detail == "" && c.extra.length == 1 && c.extra[0].from == 5;
		}
	}

	test "a failed resolve still settles the item" {
		const [server, wire, d] = serving("a");
		let item: Completion | null = null;
		const id = completion(server.requests, d, 1, null, (items: Completion[], incomplete: boolean): void => { item = items[0]; });
		server.receive(reply(id, "[{\"label\":\"ab\",\"detail\":\"d\"}]"));
		let settled = false;
		const rid = resolve(server.requests, d, item as Completion, (c: Completion): void => { settled = c.resolved && c.detail == "d"; });
		server.receive(failure(rid, "no"));
		assert settled;
	}
}
