const FENCE = "```";
const MARKUP = "\\`*[#-_";

function markedText(v: JsonValue): string {
	const text = v.asString();
	if (v.kind == JsonKind.String) { return text; }
	const language = v.getDynamicField("language").asString();
	const value = v.getDynamicField("value").asString();
	return language.byteLength > 0 ? FENCE + language + "\n" + value + "\n" + FENCE : value;
}

export function hoverText(contents: JsonValue): string {
	if (contents.kind != JsonKind.Array) { return markedText(contents).trim(); }
	const parts: string[] = [];
	for (let i = 0; i < contents.length(); i++) {
		const part = markedText(contents.at(i)).trim();
		if (part.byteLength > 0) { parts.push(part); }
	}
	return parts.join("\n\n");
}

export function documentationOf(v: JsonValue): string {
	if (v.kind == JsonKind.String) { return v.asString(); }
	const value = v.getDynamicField("value").asString();
	return v.getDynamicField("kind").asString() == "plaintext" ? plainMarkdown(value) : value;
}

// Plain text as markdown that shows it as written: its markup characters are escaped.
export function plainMarkdown(text: string): string {
	let out = "";
	const n = text.byteLength as int32;
	for (let k = 0; k < n; k++) {
		const c = text.byteSlice(k, k + 1);
		if (MARKUP.includes(c)) { out += "\\"; }
		out += c;
	}
	return out;
}

when (testBuild) {
	test "hover text joins marked strings and keeps a code block's language" {
		const parsed = JSON.parseValue("[\"one\",{\"language\":\"ms\",\"value\":\"let x\"}]");
		assert parsed.ok;
		if (parsed.ok) { assert hoverText(parsed.value) == "one\n\n```ms\nlet x\n```"; }
		const markup = JSON.parseValue("{\"kind\":\"markdown\",\"value\":\"**x** \"}");
		if (markup.ok) { assert hoverText(markup.value.getDynamicField("value")) == "**x**"; }
	}

	test "documentation in plain text has its markup escaped, markdown and strings stay as sent" {
		const plain = JSON.parseValue("{\"kind\":\"plaintext\",\"value\":\"a*b_c\"}");
		if (plain.ok) { assert documentationOf(plain.value) == "a\\*b\\_c"; }
		const markdown = JSON.parseValue("{\"kind\":\"markdown\",\"value\":\"a*b\"}");
		if (markdown.ok) { assert documentationOf(markdown.value) == "a*b"; }
		const text = JSON.parseValue("\"a*b\"");
		if (text.ok) { assert documentationOf(text.value) == "a*b"; }
		assert plainMarkdown("é \\") == "é \\\\";
	}
}
